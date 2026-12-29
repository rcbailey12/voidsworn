extends RefCounted
# Shader code for the G4 effects library (godot/fx). Grown from the A3 port of the Babylon effect shaders
# (contrib/opus/enginetest/godot/bfx_shaders.gd): same noise, curves and kinds, generalised so a particle can live in
# world space (the dynamic pools) or in a ship's own frame (MODEL_MATRIX, the attached batches), play once (period 0) or
# loop, and so every weapon family gets its own look.
#
# Particle attributes (one particle = one quad or one strip; every vertex of it carries the same 20 floats):
#   a0 = CUSTOM0 (pos, tStart)   a1 = CUSTOM1 (vel, life)   a2 = CUSTOM2 (colour, intensity)
#   a3 = CUSTOM3 (size0, size1, kind, seed)   a4 = (UV, UV2) = (period, accel, drag, spin)
# period 0 = once; accel = acceleration along the velocity direction (u/s2, torpedo boost, rockets)
# Shared kind IDs live in fx.gd. The headless registry check checks the selectors against them.
const RUPTURE := preload("res://fx/layers/rupture.gd")
# Brightness: every effect colour is multiplied by the global fx_gain (look.gd sets it per tonemapper; 0.5556 matches
# the A3 proof under Godot's ACES, which applies an exposure bias of 1.8 that Babylon's curve does not).

static func patch(code: String, target: String, replacement: String) -> String:
	if not code.contains(target):
		push_error("FX shader patch target missing: " + target)
		return code
	return code.replace(target, replacement)


# These globals are declared with their defaults in project.godot.
const COMMON := """
global uniform float scene_t;
global uniform float fx_gain;
global uniform float fx_calm;
global uniform float fx_px;
float spow(float b, float e) { return pow(max(b, 0.0), e); }
vec3 snorm(vec3 v) { float l = length(v); return l > 1e-6 ? v / l : vec3(0.0, 1.0, 0.0); }
// F3: the world size of `px` screen pixels at view depth d on a 1080-line screen. The flash counter in fx.gd uses
// this same projection scale and depth. fx_px scales every floor; 0 turns them off.
float px_world(float px, float d, mat4 P) {
	float p11 = max(abs(P[1][1]), 1e-4);
	float dd = P[3][3] > 0.5 ? 1.0 : max(d, 0.01);
	return px * fx_px * 2.0 * dd / (p11 * 1080.0);
}
float frame_world(float px, float d, mat4 P, float height) {
	float dd = P[3][3] > 0.5 ? 1.0 : max(d, 0.01);
	return px * 2.0 * dd / (max(abs(P[1][1]), 0.0001) * max(height, 1.0));
}
float h21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	// Issue 2455 (same RTX 5080 seam as world_shaders.gd issue 1939): add lattice offsets in whole numbers before
	// converting to float so the GPU compiler cannot CSE-distribute (i + offset) * c into (i * c) + c.
	ivec2 ic = ivec2(i);
	return mix(mix(h21(vec2(ic)), h21(vec2(ic + ivec2(1, 0))), f.x), mix(h21(vec2(ic + ivec2(0, 1))), h21(vec2(ic + ivec2(1, 1))), f.x), f.y);
}
float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int k = 0; k < 4; k++) { s += a * vnoise(p); p = p * 2.03 + vec2(1.7, 9.2); a *= 0.5; }
	return s;
}
float cough(float t, float s) {
	float c = 0.6 + 0.4 * vnoise(vec2(t * 6.0, s * 13.0));
	if (h21(vec2(floor(t * 5.0), s)) < 0.22) { c *= 0.12; }
	return c;
}
// reduce-flashing: fast flicker becomes slow breathing (fx_calm = 1)
float flick(float fast, float slow_t, float seed) {
	return mix(fast, 0.9 + 0.1 * sin(slow_t * 2.2 + seed * 6.0), fx_calm);
}
vec3 heatRamp(float h) {
	vec3 c = mix(vec3(0.45, 0.04, 0.01), vec3(1.0, 0.32, 0.04), smoothstep(0.0, 0.3, h));
	c = mix(c, vec3(1.0, 0.75, 0.35), smoothstep(0.3, 0.65, h));
	return mix(c, vec3(1.0, 0.96, 0.85), smoothstep(0.65, 1.0, h));
}
float pAge(float a, float per) { return per > 0.0 ? mod(a, per) : a; }
vec3 pDisp(vec3 v, float dr, float acc, float age) {
	vec3 d = dr > 0.0 ? v * (1.0 - exp(-dr * age)) / dr : v * age;
	return d + snorm(v) * 0.5 * acc * age * age;
}
"""

const DEPTH := """
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
vec3 scene_view_pos(vec2 suv, mat4 inv_proj) {
	float d = texture(depth_tex, suv).r;
	vec3 ndc = vec3(suv * 2.0 - 1.0, d);
	vec4 v = inv_proj * vec4(ndc, 1.0);
	return v.xyz / v.w;
}
"""

const HIDE := "POSITION = vec4(2.0, 2.0, 2.0, 1.0);"

# Issue 4205 (LD-15): lit volumetric smoke. The smoke and soot share of a baked card takes the battle's real sun (its
# direction and colour, fx.set_sun_light), the sector's ambient fill, silver translucency on thin edges when the sun is
# behind the card, and up to four live combat lights near it (fx.top_combat_lights, uploaded once a step by fx.gd). The
# hot emissive cores never pass through it. Its own constant, never part of COMMON: only the three smoke shaders
# (DEATH_FLIPBOOK, fx_combat_vfx SHADER_VOLUMETRIC, layers/core.gd CORE_FLIPBOOK) carry it, and their vertices pack
# the sun and four light directions at the card centre. The defaults draw the old fixed sun, so a card fx.gd has not reached yet
# looks as before. smoke_lpos: xyz the light (world), w its reach (0: off); smoke_lcol: rgb its colour times energy.
# smoke_dyn_gain is 0 on Low and the Compatibility renderer (no dynamic light at all) and halved under Reduce Flashing.
const SMOKE_LIGHT := """
uniform vec3 smoke_sun_dir = vec3(0.45, 0.70, 0.55);
uniform vec3 smoke_sun_col = vec3(1.0, 0.96, 0.90);
uniform vec3 smoke_amb_col = vec3(0.14, 0.12, 0.20);
uniform vec4 smoke_lpos[4];
uniform vec4 smoke_lcol[4];
uniform float smoke_dyn_gain = 1.0;
varying flat vec3 smoke_sun;
varying flat vec4 smoke_lights[4];
// xyz is a view-space direction (zero for an omnidirectional hit), w is squared falloff.
vec4 smoke_card_light(vec3 smoke_wp, vec4 lp, mat4 view) {
	if (smoke_dyn_gain <= 0.01 || lp.w <= 0.001) { return vec4(0.0); }
	vec3 to_l = lp.xyz - smoke_wp;
	float f = clamp(1.0 - length(to_l) / lp.w, 0.0, 1.0);
	if (f <= 0.0) { return vec4(0.0); }
	vec3 lv = (view * vec4(to_l, 0.0)).xyz;
	float lv_len = length(lv);
	return vec4(lv_len > 0.0001 ? lv / lv_len : vec3(0.0), f * f);
}
// What the smoke's shaded value is multiplied by. n: the texel's view-space normal; thin: 0 dense to 1 thin.
vec3 smoke_light(vec3 n, float thin) {
	vec3 sun = smoke_sun;
	thin = clamp(thin, 0.0, 1.0);
	// sun share and ambient fill, neutral at the defaults
	vec3 rgb = smoke_sun_col * 0.8 + smoke_amb_col * 1.43;
	// back light: thin edges glow silver when the sun is behind the card, thick cores stay dark
	float back = clamp(-sun.z, 0.0, 1.0);
	rgb += smoke_sun_col * back * thin * thin * 0.55;
	if (smoke_dyn_gain > 0.01) {
		vec3 dyn = vec3(0.0);
		for (int i = 0; i < 4; i++) {
			vec4 light = smoke_lights[i];
			if (light.w > 0.0) {
				float wrap = all(equal(light.xyz, vec3(0.0))) ? 1.0 : clamp((dot(n, light.xyz) + 0.5) / 1.5, 0.0, 1.0);
				dyn += smoke_lcol[i].rgb * light.w * (wrap + 0.6 * thin);
			}
		}
		// Issue 4209: smoke_dyn_gain already applies Reduce Flashing (0.5) and Low/Compat (0.0); apply once here.
		dyn *= smoke_dyn_gain;
		// a soft knee: overlapping flashes approach a ceiling and never clip the smoke to a white blob
		rgb += dyn / (vec3(1.0) + dyn) * 0.9;
	}
	return rgb;
}
"""

# Offline Mantaflow, 16 frames, bidirectional motion vectors and optical thickness.
# COMPAT omits depth sampling; all tiers keep the same baked visual language.
# Issue 1211: fog_disabled here and on the hull marks (SHARD, HIT_FRAGMENT, HOLE, MARK), like the streaks and the hulls
# (nebula_hulls.gd, R82), so a nebula never dulls a fireball or a scar.
const DEATH_FLIPBOOK := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
""" + COMMON + SMOKE_LIGHT + """
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D motion : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
#ifndef COMPAT
uniform sampler2D death_depth : hint_depth_texture, filter_nearest;
#endif
uniform float born = 0.0;
uniform float lifetime = 0.4;
uniform float extent = 1.0;
uniform float intensity = 1.0;
uniform float plasma = 0.0;
uniform vec3 velocity = vec3(0.0);
uniform vec3 tear_normal = vec3(0.0, 1.0, 0.0);
uniform float directional = 0.0;
uniform float ignition = 0.0;
uniform vec4 atlas_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float min_pixels = 0.0;
uniform float size_divisor = 1.0;
uniform float read_pixels = 0.0;
// Issue 4183: how far the tile's centre sits above the picture's origin, as a share of the quad AS DRAWN, up its own
// drawn axis (directional pictures only). The origin is then the point the gas leaves, whatever the view or pixel floor.
uniform float root_shift = 0.0;
uniform float soft_flash = 0.0;
// Opt-in for a flash or its body. A setting change can dim an existing picture without restarting its clock.
uniform float calm_intensity = 0.0;
uniform bool fade_soft_opacity = false;
// Issue 484 (owner: the secondaries' smoke "looks a little too even and weird"): a picture can be turned, stretched and
// toned so a cluster of them never repeats one round shape. Defaults leave every other caller as it was.
uniform float pic_spin = 0.0;
uniform vec2 pic_shape = vec2(1.0);
uniform float smoke_tone = 1.0;
// R367 (issue 1399): a faction's own death. fac_fire.a 1 turns the hot gas from the baked orange to fac_mid (cooler) and
// fac_fire.rgb (hottest), fac_prism puts a rainbow edge on it, fac_smoke keeps that share of the smoke. Defaults: today's.
uniform vec4 fac_fire = vec4(1.0, 1.0, 1.0, 0.0);
uniform vec3 fac_mid = vec3(1.0);
uniform float fac_prism = 0.0;
uniform float fac_smoke = 1.0;
varying float elapsed;
varying float particle_depth;
varying vec2 card_spot;   // this corner on the screen plane, from the card's centre, in world units
vec2 cell_uv(vec2 uv, float frame) {
	// Half-texel gutter prevents neighbouring cells bleeding under interpolation.
	return (vec2(mod(frame, 4.0), floor(frame / 4.0)) + clamp(uv, vec2(0.001), vec2(0.999))) / 4.0;
}
const float FLIPBOOK_MAX_MIP = 4.0;
vec4 _flip_tex_atlas(vec2 coord, vec2 raw_dx, vec2 raw_dy) {
#ifdef PILOT_LINEAR_ATLAS
	return texture(atlas, coord);
#else
	vec2 tex_sz = max(vec2(textureSize(atlas, 0)), vec2(4.0));
	vec2 cell_px = max(tex_sz * 0.25, vec2(1.0));
	float max_mip = min(FLIPBOOK_MAX_MIP, max(floor(log2(min(cell_px.x, cell_px.y))) - 1.0, 0.0));
	float max_grad = exp2(max_mip);
	float grad_px = max(length(raw_dx * tex_sz), length(raw_dy * tex_sz));
	float scale = grad_px > max_grad ? (max_grad * 0.999 / max(grad_px, 1e-6)) : 1.0;
	vec2 dx = raw_dx * scale;
	vec2 dy = raw_dy * scale;
	float lod = clamp(log2(max(grad_px * scale, 1.0)), 0.0, max_mip);
	float coarse_mip = lod > 0.0 ? min(ceil(lod + 0.001), max_mip) : 0.0;
	vec2 inset = min((0.501 * exp2(coarse_mip)) / cell_px, vec2(0.5));
	vec2 scaled = coord * 4.0;
	vec2 cell = floor(scaled);
	vec2 local = clamp(scaled - cell, inset, vec2(1.0) - inset);
	return textureGrad(atlas, (cell + local) * 0.25, dx, dy);
#endif
}
vec4 _flip_tex_motion(vec2 coord, vec2 raw_dx, vec2 raw_dy) {
	return texture(motion, coord);
}
vec4 _flip_tex_thickness(vec2 coord, vec2 raw_dx, vec2 raw_dy) {
	return texture(thickness, coord);
}
vec3 prism_edge(vec3 colour, float lum, vec2 uv) {
	vec2 c = uv - 0.5;
	vec3 bow = 0.55 + 0.45 * cos(6.2831853 * (atan(c.y, c.x) / 6.2831853 + vec3(0.0, 0.33, 0.67)));
	return mix(colour, bow * lum * 1.7, fac_prism * smoothstep(0.12, 0.42, length(c)) * 0.85);
}
void vertex() {
	elapsed = max(scene_t - born, 0.0);
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * elapsed;
	vec3 smoke_wp = centre;
	smoke_sun = normalize((VIEW_MATRIX * vec4(smoke_sun_dir, 0.0)).xyz);
	for (int i = 0; i < 4; i++) {
		smoke_lights[i] = smoke_card_light(smoke_wp, smoke_lpos[i], VIEW_MATRIX);
	}
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	particle_depth = -view_c.z;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	size /= size_divisor;
	if (read_pixels > 0.0) {
		size = max(size, px_world(read_pixels, -view_c.z, PROJECTION_MATRIX));
	}
	vec2 axis = (VIEW_MATRIX * vec4(tear_normal, 0.0)).xy;
	axis = length(axis) > 0.01 ? normalize(axis) : vec2(0.0, 1.0);
	vec2 up = mix(vec2(0.0, 1.0), axis, directional);
	vec2 right = vec2(up.y, -up.x);
	vec2 local = vec2(VERTEX.x, VERTEX.y) * pic_shape;
	local = vec2(local.x * cos(pic_spin) - local.y * sin(pic_spin), local.x * sin(pic_spin) + local.y * cos(pic_spin));
	vec2 offset = (right * local.x * mix(1.0, 0.6, directional) + up * local.y) * size;
	card_spot = offset;
	float root_slide = root_shift * directional * size;
	offset += up * root_slide;
	// A picture leaning at the camera stands off the plating by the same slide, taken along the line of sight: it keeps
	// clear of the soft edge below and its root stays on the same pixel.
	float root_lift = max(root_slide * (VIEW_MATRIX * vec4(tear_normal, 0.0)).z, 0.0);
	if (PROJECTION_MATRIX[3][3] > 0.5) {
		view_c.z += root_lift;
	} else {
		root_lift = min(root_lift, max(-view_c.z, 0.0) * 0.5);
		view_c *= 1.0 - root_lift / max(-view_c.z, 0.01);
	}
	particle_depth -= root_lift;
	POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
}
void fragment() {
	float age = clamp(elapsed / max(lifetime, 0.001), 0.0, 1.0);
	float live_calm = step(0.001, calm_intensity) * fx_calm;
	float softened = max(soft_flash, live_calm);
	float power = mix(intensity, min(intensity, calm_intensity), live_calm);
	float frame = mix(age * 15.0, 3.0 + sqrt(age) * 12.0, plasma);
#ifdef ROUTE_BAKED
	// A softened flash keeps the same first-cell diameter while it rises, then cools through the sequence.
	frame = mix(age, max(0.0, (age - 0.5) * 2.0), softened) * 15.0;
#endif
	float a = floor(frame); float b = min(a + 1.0, 15.0); float blend = fract(frame);
	vec2 uv = atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw;
	// Issue 4540: which way the picture's own right and up point on screen, read from how the drawn card and its picture
	// coordinates change together. A spun, leaning, flipped or mirrored card is right, in every shader patched from this one.
	vec2 spot_x = dFdx(card_spot); vec2 spot_y = dFdy(card_spot);
	vec2 pic_x = dFdx(uv); vec2 pic_y = dFdy(uv);
	float pic_turn = sign(pic_x.x * pic_y.y - pic_y.x * pic_x.y);
	vec2 card_right = (spot_x * pic_y.y - spot_y * pic_x.y) * pic_turn;
	vec2 card_up = (spot_x * pic_y.x - spot_y * pic_x.x) * pic_turn;
	card_right /= max(length(card_right), 1e-9);
	card_up /= max(length(card_up), 1e-9);
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec2 atlas_raw_dx = pic_x * 0.25;
	vec2 atlas_raw_dy = pic_y * 0.25;
	// Keep verbatim gas/normal lines for pilot.gd and fx_weapons.gd end-on jet patches.
#define texture(tex_s, tex_uv) _flip_tex_##tex_s(tex_uv, atlas_raw_dx, atlas_raw_dy)
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	// Thickness gradients make a coarse volume normal, shaded by the battle sun (issue 4205: the real one, SMOKE_LIGHT).
	vec2 e = vec2(1.0 / float(textureSize(thickness, 0).x), 0.0);
	float dx = texture(thickness, ua + e.xy).r - texture(thickness, ua - e.xy).r;
	float dy = texture(thickness, ua + e.yx).r - texture(thickness, ua - e.yx).r;
	vec3 normal = normalize(vec3((card_up * dy - card_right * dx) * 26.0, 0.5));
#undef texture
	vec3 sun = smoke_sun;
	float lit = 0.25 + 0.55 * max(dot(normal, sun), 0.0) + thick.g * 0.2;
	vec3 smoke_rgb = smoke_light(normal, 1.0 - thick.r);
	vec3 smoke = mix(vec3(0.12, 0.085, 0.18), vec3(0.42, 0.36, 0.50), lit);
	smoke *= smoke_rgb;
	vec3 core = mix(vec3(0.65, 0.76, 0.93), vec3(0.9, 0.83, 0.68), age);
	core = mix(core, mix(fac_fire.rgb, fac_mid, age), fac_fire.a);
#ifndef ROUTE_BAKED
	// The stock atlas still needs the spectral edge on hot gas, including fire ticks without a route override.
	if (fac_prism > 0.0) {
		core = prism_edge(core, dot(core, vec3(0.3, 0.55, 0.15)), UV);
	}
#endif
	ALBEDO = smoke * (1.0 - plasma) * power * fx_gain;
	// One fast ignition, then only cool gas. The caller books both bright
	// phases through flash_ok; an unbooked vent has no emissive pulse.
	float pulse = plasma * (1.0 - smoothstep(0.12, 0.85, age)) + ignition * exp(-elapsed / 0.055);
	ALBEDO += core * (0.9 + gas.r * 1.6) * pulse * power * fx_gain;
	float keep = clamp(pulse * 3.0, 0.0, 1.0);
#ifdef ROUTE_BAKED
	// Route B keeps the baked colour and heat: smoke sees the sun, the short core emits light.
	ALBEDO = gas.rgb * mix(0.55 + 0.9 * lit, 1.2 * power, thick.b) * fx_gain;
	ALBEDO *= mix(smoke_tone, 1.0, clamp(thick.b, 0.0, 1.0));
	keep = clamp(thick.b, 0.0, 1.0);
	ALBEDO *= mix(smoke_rgb, vec3(1.0), keep);   // the baked heat keeps its own light
	if (fac_fire.a > 0.0) {
		// the baked heat keeps its shape and brightness and takes the faction's colours; its smoke keeps its shading but
		// loses the baked fire's warm cast (issue 1399 round 2: a Hegemony break bloomed rose-pink), so it reads as soot
		float lum = dot(ALBEDO, vec3(0.3, 0.55, 0.15));
		vec3 ramp = mix(fac_mid, fac_fire.rgb, smoothstep(0.12, 1.1, lum)) * lum * 1.5;
		ramp = prism_edge(ramp, lum, UV);
		vec3 soot = mix(ALBEDO, vec3(lum), 0.85);
		ALBEDO = mix(ALBEDO, mix(soot, ramp, keep), fac_fire.a);
	}
#endif
	float soft_envelope = mix(1.0, sin(age * 3.14159265), softened);
	if (!fade_soft_opacity) {
		ALBEDO *= soft_envelope;
	}
	float fade = 1.0 - smoothstep(0.70, 1.0, age);
	float soft = 1.0;
#ifndef COMPAT
	float z = texture(death_depth, SCREEN_UV).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	soft = clamp((-hit.z / hit.w - particle_depth) / max(extent * 0.1, 0.05), 0.0, 1.0);
#endif
	ALPHA = gas.a * fade * soft * (elapsed < lifetime ? 1.0 : 0.0);
	if (fade_soft_opacity) {
		// Fade coverage, not RGB under full alpha: the first cell must not turn into a black card.
		ALPHA *= soft_envelope * mix(1.0, 0.45, softened);
	}
	ALPHA *= mix(fac_smoke, 1.0, keep);
}
"""

# Issue 2044: cold density and hot thickness from the same baked vent, with separate clocks and footprints.
const DAMAGE_PLUME := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform sampler2D colour_atlas : filter_linear_mipmap, repeat_disable;
uniform sampler2D heat_atlas : filter_linear, repeat_disable;
#ifndef COMPAT
uniform sampler2D plume_depth : hint_depth_texture, filter_nearest;
#endif
uniform vec3 axis_local = vec3(0.0, 1.0, 0.0);
uniform vec2 dimensions = vec2(1.0);
uniform vec3 colour_core = vec3(1.0);
uniform vec3 colour_sheath = vec3(0.0);
uniform float born = 0.0;
uniform float phase = 0.0;
uniform float period = 1.8;
uniform float life_s = 0.0;
uniform float core_clip = 0.20;
uniform vec3 world_velocity = vec3(0.0);
uniform float core_power = 0.0;
uniform bool heated_sheath = false;
uniform float density = 0.0;
uniform float gate = 1.0;
uniform bool split_stream = false;
uniform vec3 split_wisp_tint = vec3(0.0);
uniform float split_fade_start_s = 0.46;
// Issue 3019 run 5: a plume's own fade-in; 0 keeps the default ramp. The Chorus rupture mist uses 0.06 s.
uniform float fade_in_s = 0.0;
uniform float sheath_prism = 0.0;
uniform vec3 split_skin_normal = vec3(0.0);
// Issue 2908 run 6: how far the loop's gas curls across the plume. A split's compact puffs curl about twice as far.
uniform float loop_curl = 0.14;
// Issue 2908 run 7: where the loop's outer end starts to thin. A split's puffs thin from halfway, so they stay
// compact curls at the cut instead of long ribbons arching off the ship.
uniform float loop_tip = 0.87;
// Issue 2908 run 8: where the outer end is fully gone. A split's puffs keep only their root.
uniform float loop_tip_end = 1.0;
varying float plume_depth_v;
varying float plume_skin_distance;

vec4 vent_cell(sampler2D sheet, vec2 uv, float frame) {
	float f = floor(frame);
	vec2 a = vec2(mod(f, 4.0), floor(f / 4.0));
	vec2 b = vec2(mod(f + 1.0, 4.0), floor((f + 1.0) / 4.0));
	vec2 tex_sz = max(vec2(textureSize(sheet, 0)), vec2(4.0));
	vec2 cell_px = max(tex_sz * 0.25, vec2(1.0));
	float max_mip = min(4.0, max(floor(log2(min(cell_px.x, cell_px.y))) - 1.0, 0.0));
	float max_grad = exp2(max_mip);
	vec2 raw_dx = dFdx(uv) * 0.25;
	vec2 raw_dy = dFdy(uv) * 0.25;
	float grad_px = max(length(raw_dx * tex_sz), length(raw_dy * tex_sz));
	float scale = grad_px > max_grad ? (max_grad * 0.999 / max(grad_px, 1e-6)) : 1.0;
	vec2 dux = raw_dx * scale;
	vec2 duy = raw_dy * scale;
	float lod = clamp(log2(max(grad_px * scale, 1.0)), 0.0, max_mip);
	float coarse_mip = lod > 0.0 ? min(ceil(lod + 0.001), max_mip) : 0.0;
	vec2 inset = min((0.501 * exp2(coarse_mip)) / cell_px, vec2(0.5));
	vec2 local = clamp(uv, inset, vec2(1.0) - inset);
	return mix(textureGrad(sheet, (a + local) * 0.25, dux, duy), textureGrad(sheet, (b + local) * 0.25, dux, duy), fract(frame));
}

vec4 vent_heat_cell(sampler2D sheet, vec2 uv, float frame) {
	float f = floor(frame);
	vec2 a = vec2(mod(f, 4.0), floor(f / 4.0));
	vec2 b = vec2(mod(f + 1.0, 4.0), floor((f + 1.0) / 4.0));
	return mix(texture(sheet, (a + uv) * 0.25), texture(sheet, (b + uv) * 0.25), fract(frame));
}

void vertex() {
	vec3 root = MODELVIEW_MATRIX[3].xyz + mat3(VIEW_MATRIX) * world_velocity * max(scene_t - born, 0.0);
	vec3 outwards = mat3(MODELVIEW_MATRIX) * axis_local;
	float scale_k = max(length(outwards), 0.0001);
	outwards /= scale_k;
	vec2 axis = outwards.xy;
	float visible_length = length(axis);
	axis = visible_length > 0.0001 ? axis / visible_length : vec2(0.0, 1.0);
	vec2 across = vec2(axis.y, -axis.x);
	float s = VERTEX.y + 0.44;
	vec2 xy = across * VERTEX.x * dimensions.x + axis * s * dimensions.y * max(0.52, visible_length);
	vec3 view_p = root + vec3(xy, outwards.z * s * dimensions.y) * scale_k;
	plume_depth_v = -view_p.z;
	plume_skin_distance = dot(view_p - root, mat3(MODELVIEW_MATRIX) * split_skin_normal);
	POSITION = PROJECTION_MATRIX * vec4(view_p, 1.0);
}

void fragment() {
	if (scene_t < born) { discard; }
	float age = scene_t - born;
	float s = 1.0 - UV.y;
	float x = UV.x - 0.5;
	float curl = sin(s * 4.6 - age * 1.7 + phase * 6.2832) * s * s * loop_curl;
	vec4 sheet;
	float foot;
	float edge_x = x;
	float tip = 1.0 - smoothstep(loop_tip, loop_tip_end, s);
	vec3 sheath_light = colour_sheath;
	if (split_stream) {
		// Issue 4580: sample the FULL 1024px damage_vent cell (no 48 px slice, no sin(s*8) wobble).
		// Two young layers still read from different frames so the lip thins without a cotton-like tip.
		float flow = age * 3.7 + phase * 6.2832;
		edge_x = (x - curl * 0.55) / mix(0.58, 0.93, smoothstep(0.0, 0.70, s));
		float wisp_x = edge_x;
		vec2 root_uv = vec2(clamp(0.5 + edge_x * 0.54, 0.02, 0.98), mix(0.95, 0.05, s));
		vec2 wisp_uv = vec2(clamp(0.5 + wisp_x * 0.61, 0.02, 0.98), mix(0.95, 0.05, s));
		vec4 root_gas = vent_cell(colour_atlas, root_uv, 1.0 + sin(flow) * 0.8);
		vec4 wisp = vent_cell(colour_atlas, wisp_uv, 2.5 + sin(flow - s * 5.7) * 1.5);
		float haze = root_gas.a * 0.72;
		float filament = wisp.a * (1.0 - smoothstep(0.10, 0.31, abs(wisp_x))) * (1.0 - haze);
		sheet = mix(root_gas, wisp, filament / max(haze + filament, 0.0001));
		sheet.a = haze + filament;
		sheath_light = (colour_sheath * haze + split_wisp_tint * filament) / max(sheet.a, 0.0001);
		// The lip is at s = 0.06. Fade the small overlap behind it before the quad edge.
		foot = smoothstep(0.0, 0.06, s) * mix(0.68, 1.0, smoothstep(0.0, 0.20, s));
		tip = 1.0 - smoothstep(0.56, 1.0, s);
	} else {
		// Issue 4580 Neon R1: damage, wounds and hulks also sample the full damage_vent cell.
		// Widened horizontal multiplier 0.26 -> 0.48 so wounds, vents, hulks and wisps sample
		// the entire billowing silhouette (x spans [0.23..0.77]) instead of a cropped 26% interior
		// slice. Both left and right billows now read cleanly under colour_sheath tint.
		float a = fract(age / period + phase);
		float b = fract(a + 0.5);
		vec2 uv = vec2(clamp(0.5 + (x - curl) * 0.48, 0.02, 0.98), mix(0.95, 0.05, s));
		sheet = mix(vent_cell(colour_atlas, uv, b * 10.0), vent_cell(colour_atlas, uv, a * 10.0), sin(a * 3.14159265));
		foot = smoothstep(0.01, 0.12, s);
	}
	float sheath = sheet.a * density * foot * tip;
	float core = 0.0;
	if (core_power > 0.0) {
		float t = age;
		if (t < core_clip) {
			vec2 hot_uv = vec2(clamp(0.5 + x * 0.31, 0.02, 0.98), mix(0.92, 0.55, clamp(s * 2.5, 0.0, 1.0)));
			float heat = vent_heat_cell(heat_atlas, hot_uv, t / core_clip * 9.0).b;
			float pulse = smoothstep(0.0, 0.035, t) * (1.0 - smoothstep(0.055, core_clip, t));
			core = smoothstep(0.08, 0.76, heat) * pulse * (1.0 - smoothstep(0.24, 0.47, s));
		}
	}
	float soft = 1.0;
#ifndef COMPAT
	float z = texture(plume_depth, SCREEN_UV).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	float depth = -hit.z / max(hit.w, 0.000001);
	soft = smoothstep(0.0, max(dimensions.y * 0.08, 0.035), depth - plume_depth_v);
#endif
	float live = smoothstep(0.0, fade_in_s > 0.0 ? fade_in_s : (heated_sheath ? 0.04 : (split_stream ? 0.07 : 0.16)), age);
	if (life_s > 0.0) {
		float fade_start = split_stream ? split_fade_start_s : life_s * 0.42;
		live *= 1.0 - smoothstep(fade_start, life_s, age);
	}
	float core_cover = core * mix(0.88, 0.42, fx_calm) * (split_stream ? core_power * 0.74 : 1.0);
	float cover = core_cover + sheath * (1.0 - core_cover);
	if (sheath_prism > 0.0) {
		// Tint the soft edges of the baked wisps, including after the stored-light core fades.
		vec3 spectrum = 0.77 + 0.42 * cos(vec3(0.0, 2.094, 4.189) + 10.0 * edge_x + 5.0 * s - age * 1.4);
		sheath_light *= mix(vec3(1.0), spectrum, sheath_prism * smoothstep(0.08, 0.38, abs(edge_x)) * 0.65);
		// Cold coolant carries stored light along the moving density contours of the bake.
		float film = 4.0 * sheet.a * (1.0 - sheet.a);
		sheath_light += colour_core * spectrum * film * sheath_prism * 0.32 * fx_gain;
	}
	sheath_light *= 0.68 + sheet.g * 0.6;
	// A hot impact tints the same gas briefly. It cools to wound scorch, without a second flame.
	if (heated_sheath) {
		float warm = (1.0 - smoothstep(0.035, core_clip, age)) * clamp(sheet.g, 0.0, 1.0);
		sheath_light = mix(sheath_light, colour_core, warm);
	}
	// After the one-shot flash this is coloured, translucent gas, never a bloom-white source.
	if (split_stream) { sheath_light = min(sheath_light, vec3(0.92)); }
	ALBEDO = (colour_core * core_cover * (split_stream ? 1.0 : core_power) * 2.2 * fx_gain
		+ sheath_light * sheath * (1.0 - core_cover)) / max(cover, 0.0001);
	ALPHA = cover * live * gate * soft * (1.0 - smoothstep(0.36, 0.50, abs(edge_x)));
	// A Glasswright vent leaves the outer skin. The card's root and corners cannot shade the cut.
	if (dot(split_skin_normal, split_skin_normal) > 0.0) {
		ALPHA *= smoothstep(0.0, max(dimensions.y * 0.04, 0.001), plume_skin_distance);
	}
}
"""

# The export bank still requests fx:death_particles. Retire the unused procedural
# emitter and keep this slot for additive, atlas-backed death debris cards.
static var DEATH_PARTICLES := DEATH_FLIPBOOK.replace("render_mode unshaded,", "render_mode unshaded, blend_add,")


# Camera-facing sprites. See SpriteKind in fx.gd (the kind registry, issue 2176): 29 is the wet, non-emissive bio contact
# glob (fx.SpriteKind.BIO_CONTACT_GLOB, issue 1693), tinted to match the struck hull.
const TICK_EMBER := 38
const TICK_DROPLET := 39
const VENT_JET := 40
# The flash budget and SPRITE share these defaults for the bright kinds.
const FLASH_SPRITE_FLOORS := {0: 14.0, 2: 12.0, 12: 10.0, 13: 12.0, 24: 56.0}


static func flash_sprite_floor(kind: int, px: float) -> float:
	return maxf(FLASH_SPRITE_FLOORS[kind], floorf(clampf(px, 0.0, 4000.0)))


const WEAPON_MASKS := preload("res://render/weapon_layer_masks.gd")
const ROCKET_SMOKE := 37
const SPR_NOVA_LEGACY := 41
const SPRITE := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + WEAPON_MASKS.SPRITE + ("\nconst int SPR_NOVA_LEGACY = %d;\n" % SPR_NOVA_LEGACY) + """
uniform float gate = 1.0;
uniform bool hit_vent = false; // only the hull-local hit pool, never the death jet
uniform float throat_mode = 0.0; // issue 3140: 1.0 for recessed faction-matched engine throat glow
uniform float throat_burn = 0.0; // 0 parked banked interior -> 1 full cruise drive heart
uniform float throat_style = 0.0; // 0 Sunward, 1 Meridian rect, 2 Hullbreaker soot-rimmed, 3 Chorus bio vent, 4 Glasswright optic, 5 Eclipse violet ring
uniform float throat_aspect = 1.0; // physical nozzle width/height ratio from hp_eng extras
uniform vec2 throat_parked = vec2(2.0, 1.0); // issue 4154: a parked drive seen from afar: smallest size in pixels, light gain
uniform vec3 throat_deep = vec3(0.42, 0.09, 0.015);
uniform vec3 throat_mid = vec3(0.96, 0.34, 0.05);
uniform vec3 throat_hot = vec3(1.0, 0.62, 0.16);
uniform vec3 throat_burn_col = vec3(1.0, 0.92, 0.72);
uniform vec3 throat_base = vec3(0.05, 0.025, 0.015);
uniform sampler2D throat_atlas : filter_linear, repeat_disable;
uniform sampler2D throat_thick : filter_linear, repeat_disable;
uniform sampler2D kit_flake : filter_linear, repeat_disable;
uniform sampler2D w2_flow : filter_linear, repeat_enable;
varying vec2 vUv;
varying vec4 vCol;
varying vec4 vInfo;
varying float vLife;
varying float vDepth;
varying float vPastContact;
varying float vWetBolt;
#ifdef SOFT
""" + DEPTH + """
#endif
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	float age = pAge(a, a4.x);
	float life = a1.w;
	vUv = vec2(0.0); vCol = vec4(0.0); vInfo = vec4(0.0); vLife = life; vPastContact = 0.0;
	vWetBolt = int(a3.z + 0.5) == 31 && a4.w < 0.0 ? 1.0 : 0.0;
	if (a < 0.0 || age >= life || (a4.x < 0.0 && scene_t >= -a4.x) || gate <= 0.0 || a2.a <= 0.0) {
		""" + HIDE + """
	} else {
		float t = age / life;
		int k = int(a3.z + 0.5);
		bool wet_drop = k == 29;
		if (wet_drop) { k = 15; } // share the flight glob's motion, not its bright pixel floor
		float g = t;
		if (k == 1 || k == 20 || k == 25 || k == 26) { g = 1.0 - spow(1.0 - t, 2.2); }
		else if (k == 2 || k == 5 || k == 18) { g = sqrt(t); }
		else if (k == 3 || k == 7 || k == 8) { g = 1.0 - spow(1.0 - t, 1.6); }
		else if (k == 4 || k == 11 || k == 13 || k == 14 || k == 15 || k == 16 || k == 17 || k == 19 || k == 21 || k == 22 || k == 23) { g = 0.0; }
		else if (k == 12) { g = t * t; }
		else if (k >= 30 && k <= 32) { g = 0.0; }
		else if (k == 37) { g = 1.0 - spow(1.0 - t, 2.2); }
		else if (k == 40) { g = 1.0 - spow(1.0 - t, 2.0); }
		float size = mix(a3.x, a3.y, g);
		// F3 round 2: a3.w carries the seed in its fraction and, in its whole part, an explicit on-screen floor in pixels
		// for this one sprite (impact, muzzle and kill flashes that must read from the battle camera); 0 means the kind's
		float sd = fract(a3.w);
		float fpx = floor(a3.w);
		vec3 disp = pDisp(a1.xyz, a4.z, a4.y, age);
		vec3 lp = a0.xyz + disp;
		if (k == 15) { lp += vec3(sin(age * 9.0 + sd * 20.0), cos(age * 7.0 + sd * 13.0), sin(age * 8.0 + sd * 5.0)) * size * 0.12; }
		vec3 c = (MODEL_MATRIX * vec4(lp, 1.0)).xyz;
		float ang = sd * 6.2831853 + age * a4.w;
		vec4 vp = VIEW_MATRIX * vec4(c, 1.0);
		// POSITION is projected manually. Fragment VERTEX still belongs to the
		// batch origin, so soft particles need this particle's actual depth.
		vDepth = -vp.z;
		// F3: a minimum on-screen size per kind (diameter in pixels at 1080 lines), so a frigate's muzzle flash, a bolt or a
		// spark never shrinks below a few pixels (sub-pixel quads drop out of the raster and vanish at distance). A sprite
		// grown to the floor dims as it grows, but by less than its area (pops and bolts get f times their light, the rest
		// f^0.8), so distant and small effects read brighter without blowing out. Smoke, soot and gas have no floor (no haze).
		float flo = 0.0;
		bool throat_no_spin = false;
		bool throat_card = false;
		if (k == 24) { flo = %.1f; }
		else if (k == 25 || k == 26) { flo = 24.0; }
		else if (k == 0 || k == 17) { flo = %.1f; }
		else if (k == 2 || k == 14) { flo = %.1f; }
		// A negative unused end size keeps the Iris glint inside its physical aperture.
		else if (k == 13) { flo = a3.y < 0.0 ? 0.0 : %.1f; }
		else if (k == 12 || k == 15 || k == 18) { flo = %.1f; }
""" % [FLASH_SPRITE_FLOORS[24], FLASH_SPRITE_FLOORS[0], FLASH_SPRITE_FLOORS[2], FLASH_SPRITE_FLOORS[13], FLASH_SPRITE_FLOORS[12]] + """
		else if (k == 5 || k == 16 || k == 23) { flo = 9.0; }
		else if (k == 1) { flo = 8.0; }
		else if (k == 22) { flo = 6.0; }
		else if (k == 19 || k == 21 || k == 38) { flo = 4.5; }
		else if (k == 4 || k == 11) {
			flo = throat_mode > 0.5 ? mix(throat_parked.x, 2.0, throat_burn) : 3.0;
			throat_no_spin = throat_mode > 0.5 && throat_style > 0.5;
			// Issue 3904: an engine throat is a card across the bore, facing aft: a1.xyz carries the nozzle axis, not a
			// velocity, so it never drifts.
			throat_card = throat_mode > 0.5;
			if (throat_card) {
				c = (MODEL_MATRIX * vec4(a0.xyz, 1.0)).xyz;
				vp = VIEW_MATRIX * vec4(c, 1.0);
				vDepth = -vp.z;
			}
		}
		if (wet_drop) { flo = 3.0; }
		// Issue 4154: at the battle camera (170) a parked bell is a few pixels wide and its lip hides the throat. Up close
		// (over about 26 pixels) nothing changes. From afar the card comes up to the lip, leans to the eye and brightens.
		float throat_far = 0.0;
		if (throat_card) {
			float card_px = size / max(px_world(1.0, -vp.z, PROJECTION_MATRIX), 1e-6);
			throat_far = (1.0 - smoothstep(12.0, 26.0, card_px)) * (1.0 - throat_burn);
			c += snorm((MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz) * (a4.y * length(MODEL_MATRIX[0].xyz) * throat_far);
			vp = VIEW_MATRIX * vec4(c, 1.0);
			vDepth = -vp.z;
		}
		bool own = fpx > flo;
		bool glob = k == 15 || k == 39; // Bio globs and acid droplets have the same vertex motion and floor response.
		flo = max(flo, fpx);
		float boost = 1.0;
		if (flo > 0.0) {
			float mn = px_world(flo, -vp.z, PROJECTION_MATRIX);
			if (size < mn) {
				float gf = mn / max(size, 1e-5);
				// pops and bolts keep their brightness per pixel falling only as 1/f (their total light grows with the
				// floor); the rest dims a little faster (f^-1.2). A sprite with its own floor (round 2: the moments that
				// must land) dims only as f^-0.5, so a far hit is a big bright flash, not a big faint one.
				float dimx = (k == 0 || k == 2 || k == 5 || k == 13 || k == 14 || k == 16 || k == 17) ? -1.0 : -1.2;
				if (own) { dimx = -0.5; }
				boost = (glob || k == 23) ? 1.0 : clamp(spow(gf, dimx), 0.03, 1.0);
				if (wet_drop) { boost = clamp(spow(gf, dimx), 0.03, 1.0); } // the contact glob dims like a plain sprite
				size = mn;
			}
		}
		// Death cores and narrow fires keep their surface brightness at the floor.
		// Enlarging an almost subpixel craft flame must not make it a faint dot.
		// Explicit smoke/gas floors preserve opacity, without adding any light.
		if (k == 24 || k == 25 || k == 26 || k == 37 || (own && (k == 3 || k == 7 || k == 8))) { boost = 1.0; }
		if (throat_card) { boost = mix(boost, throat_parked.y, throat_far); }
		vec2 q = VERTEX.xy;
		if (k == 14 || glob || k == 23 || k == 27 || (k >= 30 && k <= 33) || k == 36 || k == 37 || k == 40) {
			// stretched along the screen-space motion (bolts, globs and directional jets read as moving, not as dots)
			vec3 vw = (MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz;
			vec2 sv = (VIEW_MATRIX * vec4(vw, 0.0)).xy;
			float sl = length(sv);
			vec2 dx = sl > 1e-4 ? sv / sl : vec2(1.0, 0.0);
			vec2 dy = vec2(-dx.y, dx.x);
			float st = k == 23 ? 1.4 : (k == 14 ? 1.0 + clamp(sl * 0.012, 0.0, 1.6) : 1.0 + clamp(sl * 0.006, 0.0, 0.6));
			q = k == 27 ? dx * VERTEX.x * 1.85 + dy * VERTEX.y * 0.62 : dx * VERTEX.x * st + dy * VERTEX.y;
			if (k == 40) {
				q = dx * (VERTEX.x + 0.45) * 2.3 + dy * VERTEX.y * 0.50;
			} else if (k >= 30 && k <= 37) {
				float stretch = k == 37 ? 2.35 : (k == 30 ? 1.95 : (k == 32 ? 1.38 : 1.62));
				q = dx * VERTEX.x * stretch + dy * VERTEX.y * (k == 37 ? 0.78 : 1.0);
			}
		} else {
			float spin_a = throat_no_spin ? 0.0 : ang;
			float cs = cos(spin_a);
			float sn = sin(spin_a);
			q = vec2(cs * VERTEX.x - sn * VERTEX.y, sn * VERTEX.x + cs * VERTEX.y);
		}
		if (throat_card) {
			// Lies in the nozzle's exit plane, deep in the bell: edge-on from the side (the bell hides it), in
			// perspective from the stern (the bell walls frame it), never a camera-facing disc poking past the lip.
			vec3 ax = snorm((MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz);
			vec3 up_ref = abs(ax.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
			vec3 t1 = snorm(cross(ax, up_ref));
			vec3 t2 = cross(ax, t1);
			t1 = mix(t1, INV_VIEW_MATRIX[0].xyz, throat_far * 0.65);
			t2 = mix(t2, INV_VIEW_MATRIX[1].xyz, throat_far * 0.65);
			// Centred on the lip, the bell's own top wall hides half of a far card, so it also stands clear behind the lip.
			c += ax * (size * 0.40 * throat_far);
			vp = VIEW_MATRIX * vec4(c + (t1 * q.x + t2 * q.y) * size, 1.0);
			vDepth = -vp.z;
		} else {
			vp.xy += q * size;
		}
		if (a4.x < 0.0) {
			// Clip the billboard as well as its centre: pixel floors can put its nose ahead of contact.
			vec3 stop = (VIEW_MATRIX * MODEL_MATRIX * vec4(a0.xyz + a1.xyz * life, 1.0)).xyz;
			vec3 axis = (VIEW_MATRIX * MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz;
			vPastContact = dot(vp.xyz - stop, axis);
		}
		POSITION = PROJECTION_MATRIX * vp;
		vUv = VERTEX.xy * 2.0;
		float power = a2.a;
		// Pooled flashes may have been submitted before the option changed. Keep the size and soften the remaining pulse.
		if (fx_calm > 0.5 && (k == 0 || (k == 13 && power > 1.25) || (life <= 0.6 && power >= 4.0 && (k == 2 || k == 12 || k == 24)))) {
			power = min(power, 1.25) * sin(t * 3.14159265);
		}
		vCol = vec4(a2.rgb, power * gate * boost);
		vInfo = vec4(t, a3.z, sd, age);
	}
}
void fragment() {
	float t = vInfo.x; int k = int(vInfo.y + 0.5); float seed = vInfo.z; float age = vInfo.w; float I = vCol.a;
	vec2 p = vUv;
	float r = length(p);
	if (k != 40 && r > 1.0) { discard; }
	if (vPastContact > 0.0) { discard; }
	vec3 add = vec3(0.0); vec3 base = vec3(0.0); float alpha = 0.0;
	float star = exp(-abs(p.x) * 40.0) * exp(-abs(p.y) * 3.0) + exp(-abs(p.y) * 40.0) * exp(-abs(p.x) * 3.0);
	if (k == 0) {
		float f = (1.0 - t) * (1.0 - t) * I;
		add = vCol.rgb * exp(-r * r * 5.0) * f + vec3(exp(-r * r * 30.0)) * f * 0.8 + vCol.rgb * f * 0.5 * star;
	} else if (k == SPR_NOVA_LEGACY) {
		// Temporary Nova default, equivalent to the legacy moving glow until the bench pick.
		add = vCol.rgb * min(exp(-r * r * 4.0) * 0.7 + exp(-r * r * 24.0) * 0.6, 1.0) * I;
	} else if (k == 24) {
		float f = (1.0 - smoothstep(0.18, 1.0, t)) * I;
		add = (vCol.rgb * exp(-r * r * 5.0) + vec3(1.0) * exp(-r * r * 22.0) * 0.7) * f;
	} else if (k == 1 || k == 25 || k == 26) {
		float n = fbm(p * 1.7 + vec2(seed * 13.1, seed * 7.7) + vec2(0.0, -t * 1.2));
		float dens = (1.0 - r) * 1.4 + (n - 0.5) * 1.15;
		float thr = t * 1.1;
		float m = smoothstep(thr, thr + 0.35, dens);
		float heat = clamp(dens - thr, 0.0, 1.0) * (1.0 - t * 0.6);
		vec3 flame = k == 26 ? vCol.rgb * (0.5 + 1.8 * heat) + mix(vCol.rgb, vec3(1.0), 0.5) * pow(heat, 4.0) * 0.3 : heatRamp(heat) * mix(vec3(1.0), vCol.rgb * 1.6, 0.25);
		add = flame * I * (0.5 + 2.6 * heat * heat) * m * smoothstep(0.0, 0.05, t);
	} else if (k == 2) {
		float f = spow(1.0 - t, 1.5) * I;
		add = vCol.rgb * exp(-r * r * 3.0) * f + vec3(exp(-r * r * 10.0)) * f;
	} else if (k == 3 || k == 8) {
		float n = fbm(p * 1.3 + vec2(seed * 11.3, seed * 5.1) + vec2(t * 0.4, 0.0));
		float dens = (1.0 - r) * 1.25 + (n - 0.5) * 0.95;
		float m = smoothstep(0.05, 0.55, dens);
		alpha = m * I * smoothstep(0.0, 0.12, t) * spow(1.0 - t, 1.3);
		base = vCol.rgb * (0.7 + 0.6 * n);
		if (k == 3) { add = vec3(1.0, 0.4, 0.1) * spow(1.0 - t, 6.0) * 0.9 * alpha; }
	} else if (k == 27) {
		// A tapered, ragged sheet, stretched in the hit's outward velocity direction in vertex().
		vec2 flow = p + vec2(seed * 9.1, seed * 4.3);
		float n = fbm(flow * 2.2 + vec2(-t * 0.8, t * 0.2));
		float taper = 0.7 + 0.3 * p.x;
		float edge = length(vec2(p.x, p.y / taper));
		float dens = (1.0 - edge) + (n - 0.5) * 1.7;
		alpha = smoothstep(0.05, 0.7, dens) * I * smoothstep(0.0, 0.035, t) * spow(1.0 - t, 0.85);
		base = vCol.rgb * (0.65 + 0.55 * n);
	} else if (k == 40) {
		// Issue 2048: directional hull-rupture vent jet (replaces round white small-death bow puff).
		// u=0 sits at the breach mouth on the hull, u=1 is the sheared outer tip.
		float u = clamp(p.x * 0.5 + 0.5, 0.0, 1.0);
		float n1 = fbm(vec2(u * 3.6 - t * 4.2 + seed * 7.3, p.y * 2.8 + seed * 11.1));
		float n2 = fbm(vec2(u * 7.2 - t * 7.0 + seed * 3.1, p.y * 5.2 - seed * 5.7));
		float half_w = mix(0.18, 0.72, sqrt(u)) * (1.0 - 0.35 * smoothstep(0.65, 1.0, u));
		float ay = abs(p.y) / max(half_w, 0.05);
		float body = (1.0 - smoothstep(0.32, 1.0, ay + (n1 - 0.5) * 0.55)) * smoothstep(0.0, 0.06, u) * (1.0 - smoothstep(0.62, 1.0, u));
		float core_ax = exp(-u * 4.5) * exp(-ay * ay * 3.2);
		float heat_fade = (1.0 - smoothstep(0.05, 0.72, t)) * smoothstep(0.0, 0.04, t);
		float gas_fade = smoothstep(0.0, 0.05, t) * spow(1.0 - t, 1.15);
		alpha = clamp(body * (0.55 + 0.55 * n2) * gas_fade * 0.65, 0.0, 1.0);
		base = mix(vCol.rgb * 0.30, vec3(0.14, 0.14, 0.16), 0.55) * (0.65 + 0.55 * n1);
		vec3 hot_c = mix(vCol.rgb, vec3(1.0), 0.55 * core_ax);
		float calm_k = mix(1.0, 0.15, fx_calm);
		add = (hot_c * core_ax * 2.4 + vCol.rgb * body * (0.35 + 0.65 * n2) * exp(-u * 1.9) * 0.85) * I * heat_fade * calm_k;
		if (hit_vent) {
			// A hit vents pressure and the hull's own light, not another explosion or a dark smoke cap.
			alpha *= 0.36;
			base = vCol.rgb * 0.55;
			add = vCol.rgb * body * (0.35 + 0.65 * n2) * exp(-u * 1.7) * gas_fade * I * calm_k;
		}
	} else if (k == 7 || k == 20) {
		float n = fbm(p * 1.6 + vec2(seed * 9.1, seed * 4.3) + vec2(0.0, -age * 1.4));
		float dens = (1.0 - r) * 1.1 + (n - 0.5) * 1.3;
		float m = smoothstep(0.1, 0.75, dens);
		alpha = m * I * smoothstep(0.0, 0.08, t) * spow(1.0 - t, 1.5);
		base = vCol.rgb * (0.8 + 0.4 * n);
		if (k == 20) { add = vCol.rgb * 0.35 * alpha * (0.5 + n); }
	} else if (k == 4 || k == 11) {
		// issue 461 (found by the issue 504 worker): the engine core's fast flicker swings 0.95 to 1.0, not 0.85 to 1.0, so
		// the white centre can never add up to a general flash at the close cameras (60 and 26) with many engines on screen
		float fl = flick(0.95 + 0.05 * vnoise(vec2(scene_t * 31.0, seed * 9.0)), scene_t, seed);
		if (k == 11) { fl *= mix(cough(scene_t, seed), 0.7, fx_calm); }
		vec3 std_add = (vCol.rgb * exp(-r * r * 4.0) + mix(vec3(1.0), vCol.rgb, 0.12) * exp(-r * r * 14.0) * 1.6) * I * fl;
		if (throat_mode > 0.5) {
			// Issue 3140 (RULEBOOK 6.9a): 6-faction recessed engine interior sampled from the RTX 5080 Cycles-baked
			// lw_muzzle_heat atlas, shaped to each faction's physical nozzle geometry and canon palette.
			int ts = int(throat_style + 0.5);
			float asp = clamp(throat_aspect, 0.45, 3.0);
			vec2 sp = p;
			if (ts == 1) {
				sp = asp >= 1.0 ? vec2(p.x, p.y * asp) : vec2(p.x / asp, p.y);
			}
			float bio_breath = (ts == 3) ? (0.88 + 0.12 * sin(scene_t * 3.4 + seed * 6.2831853)) : 1.0;
			vec2 tuv = clamp(sp * (0.28 / bio_breath) + 0.5, vec2(0.01), vec2(0.99));
			// Issue 3904: lw_muzzle_heat is a one-shot heat bloom that fades frame by frame (mean heat 0.54 at frame 0 to
			// 0.16 at frame 15). Wrapping 15 -> 0 snapped the throat from dim to 3x brighter once a loop; it now runs
			// there and back over the brighter frames 0..7, and f_gain (measured from the atlas) holds its energy level.
			// The loop rate is fixed: a rate that followed throat_burn moved the phase by scene_t times the rate change,
			// so late in a battle every throttle step scrubbed many loops at once (Artoo on PR 3913).
			float f_tri = fract(scene_t * 0.16 + seed);
			float f_phase = (1.0 - abs(f_tri * 2.0 - 1.0)) * 7.0;
			float fi0 = floor(f_phase);
			float fi1 = min(fi0 + 1.0, 7.0);
			float f_gain = 0.82 + 0.063 * f_phase;
			vec2 uv0 = (vec2(mod(fi0, 4.0), floor(fi0 / 4.0)) + tuv) * 0.25;
			vec2 uv1 = (vec2(mod(fi1, 4.0), floor(fi1 / 4.0)) + tuv) * 0.25;
			float fb = fract(f_phase);
			vec4 ta = mix(texture(throat_atlas, uv0), texture(throat_atlas, uv1), fb);
			vec4 th = mix(texture(throat_thick, uv0), texture(throat_thick, uv1), fb);
			float body = ta.a;
			float core_heat = clamp(th.r * 1.45 + ta.r * 0.35, 0.0, 1.0) * body;
			float liner_heat = clamp(th.g * 0.90 + th.b * 0.45, 0.0, 1.0) * body;
			vec3 hot_col = mix(throat_hot, throat_burn_col, throat_burn);
			if (ts == 1) {
				// Meridian Directorate: crisp rectangular/slotted naval drive bell, cool blue-white core -> pale cyan lip.
				vec2 half_box = asp >= 1.0 ? vec2(0.62, 0.62 / asp) : vec2(0.62 * asp, 0.62);
				float box_d = length(max(abs(p) - half_box, vec2(0.0)));
				float slot_mask = (1.0 - smoothstep(0.04, 0.24, box_d));
				float lip_band = (1.0 - smoothstep(0.08, 0.24, box_d)) * smoothstep(0.0, 0.14, box_d) * body;
				vec3 core_lit = throat_deep * (liner_heat * 0.65) + throat_mid * (lip_band * 0.72 + liner_heat * mix(0.80, 1.25, throat_burn)) + hot_col * (core_heat * mix(1.05, 1.95, throat_burn));
				alpha = clamp(slot_mask * body * 0.24 * (1.0 - throat_burn * 0.45), 0.0, 0.32);
				base = throat_base;
				add = core_lit * slot_mask * I * fl;
			} else if (ts == 2) {
				// Ashfall Hullbreakers: hot-orange/amber recessed industrial throat -> darkened soot-rimmed nozzle lip.
				float soot_rim = smoothstep(0.48, 0.88, r) * body;
				vec3 industrial = throat_deep * (liner_heat * 0.95) + throat_mid * (liner_heat * mix(0.95, 1.45, throat_burn)) + hot_col * (core_heat * mix(0.90, 1.85, throat_burn));
				alpha = clamp((body * 0.38 + soot_rim * 0.32) * (1.0 - throat_burn * 0.35), 0.0, 0.58);
				base = throat_base;
				add = industrial * (1.0 - soot_rim * 0.42) * I * fl;
			} else if (ts == 3) {
				// Chorus: organic peristaltic siphon vent (zero metal), bioluminescent amber-lime recessed organ glow.
				float organ = clamp(liner_heat * 0.85 + core_heat * 0.95, 0.0, 1.2) * bio_breath;
				vec3 bio_lit = throat_deep * (liner_heat * 0.80) + throat_mid * (organ * mix(0.85, 1.35, throat_burn)) + hot_col * (core_heat * mix(0.80, 1.65, throat_burn) * bio_breath);
				alpha = clamp(body * 0.42 * (1.0 - throat_burn * 0.35), 0.0, 0.48);
				base = throat_base;
				add = bio_lit * I * fl;
			} else if (ts == 4) {
				// Glasswrights: faceted kiln-focus optical emitter ring, warm gold-white / cyan-prismatic focus core, zero soot.
				float fd = (r - 0.52) / 0.14;
				float focus_ring = exp(-(fd * fd)) * body;
				vec3 optic_lit = throat_deep * (liner_heat * 0.65) + throat_mid * (focus_ring * mix(0.95, 1.45, throat_burn) + liner_heat * 0.55) + hot_col * (core_heat * mix(1.05, 1.90, throat_burn));
				alpha = 0.0;
				base = throat_base;
				add = optic_lit * I * fl;
			} else if (ts == 5) {
				// Eclipse: dark monolithic shade disc ringed by pure violet corona only (R372: zero orange, zero green).
				float shade_disc = (1.0 - smoothstep(0.42, 0.56, r)) * body;
				float ed = (r - 0.64) / 0.11;
				float ec_ring = exp(-(ed * ed)) * body;
				float id = (r - 0.52) / 0.08;
				float inner_lip = exp(-(id * id)) * liner_heat;
				vec3 ec_lit = throat_deep * (liner_heat * 0.55 * (1.0 - shade_disc * 0.82)) + throat_mid * (ec_ring * mix(1.05, 1.65, throat_burn)) + hot_col * ((ec_ring * 0.72 + inner_lip * 0.45) * mix(0.90, 1.75, throat_burn));
				alpha = clamp(shade_disc * 0.78 * (1.0 - throat_burn * 0.18), 0.0, 0.82);
				base = throat_base;
				add = ec_lit * I * fl;
			} else {
				// Sunward Crusade (ts == 0): banked deep-amber coal bed -> white-gold furnace heart.
				vec3 deep_coal = throat_deep;
				vec3 ember_liner = throat_mid;
				vec3 furnace = deep_coal * (liner_heat * 0.85) + ember_liner * (liner_heat * mix(0.85, 1.35, throat_burn)) + hot_col * (core_heat * mix(0.95, 1.85, throat_burn));
				alpha = clamp(body * 0.36 * (1.0 - throat_burn * 0.5), 0.0, 0.45);
				base = throat_base;
				add = furnace * I * fl;
			}
			// Issue 3904: at a full cruise burn the throat heart stays under the AgX shoulder (it clipped to a white
			// disc at about 3x before) and holds one energy level through the flipbook.
			add *= f_gain * mix(1.0, 0.55, throat_burn);
		} else {
			add = std_add;
		}
	} else if (k == 5) {
		float f = (1.0 - t) * (1.0 - t) * I;
		add = vec3(1.0, 0.6, 0.25) * exp(-r * r * 6.0) * f + vec3(exp(-r * r * 30.0)) * f + vec3(1.0, 0.7, 0.4) * star * f * 0.6;
	} else if (k == 12) {
		float f = t * t * I;
		float ray = spow(abs(cos(atan(p.y, p.x) * 3.0 + age * 9.0)), 24.0) * (1.0 - r);
		add = vCol.rgb * exp(-r * r * 4.0) * f + vec3(exp(-r * r * 25.0)) * f * 1.5 + vCol.rgb * f * 0.8 * ray;
	} else if (k == 13) {
		// Issue 3130: authored w2_flow plasma core instead of a flat 4-point star (zero ungated floor)
		float fl = flick(0.84 + 0.16 * vnoise(vec2(scene_t * 36.0, seed)), scene_t, seed);
		float env = smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(vLife - 0.15, vLife, age));
		vec4 wf = texture(w2_flow, vec2(r * 1.3 - age * 2.4 + seed, atan(p.y, p.x) * 0.159155 + 0.5));
		vec3 core_col = mix(vCol.rgb, vec3(0.96, 0.97, 1.0), 0.36);
		float halo_m = exp(-r * r * 3.8) * wf.g * 1.25;
		float hot_m = exp(-r * r * 14.0) * clamp(wf.r * 1.10 + wf.g * 0.45, 0.0, 1.35);
		add = (vCol.rgb * halo_m + core_col * hot_m) * I * fl * env;
	} else if (k == 14) {
		// plasma: a churning molten core and a wobbling corona, nothing like a laser's hard line
		float n = fbm(p * 2.2 + vec2(seed * 7.0 - age * 6.0, age * 3.0));
		float n2 = fbm(p * 4.5 + vec2(age * 9.0, seed * 3.0));
		float core = smoothstep(0.55, 0.0, r + (n - 0.5) * 0.35);
		float corona = exp(-r * r * 2.2) * (0.55 + 0.6 * n2) * smoothstep(1.0, 0.6, r + (n2 - 0.5) * 0.4);
		vec3 hot = mix(vCol.rgb, vec3(0.88, 0.96, 1.0), core * core * 0.6);
		add = (hot * core * 1.8 + vCol.rgb * corona * 1.1) * I;
	} else if (k == 15 || k == 29 || k == 39) {
		// Bio globs and acid droplets wobble; the wet contact glob (29) has no bioluminescent heart.
		float n = fbm(p * 2.0 + vec2(seed * 5.0, age * 2.0));
		float body = smoothstep(0.85, 0.55, r + (n - 0.5) * 0.45);
		float heart = exp(-r * r * 6.0) * (0.6 + 0.4 * sin(age * 11.0 + seed * 9.0));
		float rim = smoothstep(0.45, 0.8, r + (n - 0.5) * 0.3) * body;
		if (k == 29) {
			alpha = body * I * (1.0 - smoothstep(0.15, 1.0, t));
			base = vCol.rgb * (0.65 + n * 0.35 + rim * 0.22);
		} else {
			alpha = body * I * 0.9;
			base = (k == 39 ? vCol.rgb * 0.075 : vec3(0.05, 0.06, 0.03)) * (0.6 + n);
			add = vCol.rgb * (heart * 1.8 + rim * 0.6) * I;
		}
	} else if (k == 16) {
		// A filled tumbling chip, with broad facets rather than thin cross arms.
		vec3 facet = texture(kit_flake, p * 0.5 + 0.5).rgb;
		float pulse = 0.8 + 0.2 * sin(age * 8.0 + seed * 17.0);
		float fade = spow(1.0 - t, 1.3) * I;
		add = (vCol.rgb * facet.b * 1.5 + mix(vCol.rgb, vec3(1.0), 0.75) * facet.r) * fade * pulse;
	} else if (k == 17) {
		// star torpedo: a little sun, churning surface, corona rays
		float n = fbm(p * 3.0 + vec2(age * 2.0, seed * 4.0));
		float sphere = smoothstep(0.42, 0.36, r);
		float ray = spow(abs(cos(atan(p.y, p.x) * 6.0 + age * 1.5 + seed * 4.0)), 18.0) * exp(-r * 2.5);
		add = (mix(vCol.rgb, vec3(1.0, 0.98, 0.9), 0.6) * sphere * (1.2 + 0.8 * n) + vCol.rgb * exp(-r * r * 4.0) * 0.8 + vCol.rgb * ray * 1.2) * I;
	} else if (k >= 30 && k <= 32) {
		vec2 bolt = bolt_sprite(p, k, age, seed);
		if (vWetBolt > 0.5) {
			alpha = clamp(max(bolt.x, bolt.y) * I, 0.0, 0.86);
			base = vCol.rgb * mix(0.48, 1.38, clamp(bolt.x, 0.0, 1.0));
		} else {
			vec3 hot = mix(vCol.rgb, vec3(1.0), k == 31 ? 0.30 : 0.72);
			add = (hot * bolt.x * 0.88 + vCol.rgb * bolt.y * 0.38) * I;
			if (k == 32) {
				alpha = bolt.y * 0.72;
				base = vCol.rgb * 0.095;
			}
		}
	} else if (k >= 33 && k <= 36) {
		float env = smoothstep(0.0, 0.13, t) * (1.0 - smoothstep(0.22, 1.0, t));
		add = vCol.rgb * muzzle_sheath(p, k, t, seed) * env * I * mix(1.0, 0.57, fx_calm);
	} else if (k == 37) {
		float n = fbm(p * vec2(4.0, 2.5) + vec2(seed * 9.3 + t, -t * 1.7));
		float edge = length(vec2(p.x, p.y + (n - 0.5) * 0.22));
		float density = 1.0 - edge + (n - 0.5) * 0.68;
		alpha = smoothstep(0.12, 0.72, density) * smoothstep(0.02, 0.16, t) * spow(1.0 - t, 1.5) * I;
		base = vCol.rgb * (0.74 + n * 0.35);
	} else if (k == 18) {
		float f = sin(3.14159 * t) * I;
		add = vCol.rgb * exp(-r * r * 2.5) * f;
	} else if (k == 19 || k == 38) {
		float f = spow(1.0 - t, 1.2) * I;
		vec3 c = k == 38 ? mix(vCol.rgb, vec3(1.0), (1.0 - t) * 0.25) : mix(vec3(1.0, 0.85, 0.5), vCol.rgb, t);
		add = c * (exp(-r * r * 18.0) * 1.5 + exp(-r * r * 4.0) * 0.25) * f;
	} else if (k == 21) {
		float f = I * (1.0 - t);
		add = heatRamp(1.0 - t) * exp(-r * r * 3.0) * f;
	} else if (k == 22) {
		float st = floor(t * 4.0) / 4.0 + 0.25;
		add = (vCol.rgb * exp(-r * r * 5.0) * st + vec3(exp(-r * r * 24.0)) * st * st) * I;
	} else if (k == 23) {
		float body = smoothstep(0.32, 0.22, length(p * vec2(0.55, 1.9)));
		float eng = exp(-dot(p + vec2(0.55, 0.0), p + vec2(0.55, 0.0)) * 30.0);
		alpha = body * I;
		base = vec3(0.09, 0.09, 0.1);
		add = vCol.rgb * eng * 2.5 * I;
	}
	float win = k == 40 ? 1.0 : (1.0 - r * r);
	add *= win * win;
#ifdef SOFT
	float scene_z = -scene_view_pos(SCREEN_UV, INV_PROJECTION_MATRIX).z;
	float soft = clamp((scene_z - vDepth) / mix(0.6, 0.08, throat_mode), 0.0, 1.0);
	soft = mix(soft, max(soft, 0.38), throat_mode);
	add *= soft;
	alpha *= soft;
#endif
	ALBEDO = clamp(base * alpha + add * fx_gain, 0.0, 512.0);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""

# Issue 3157 (was 2048): faction running lights for ship idle motion (fx/fx_idle.gd), on by default (Ryan Dec 7 2026).
# One draw call per ship: each lamp packs Layer 0 (hot core) and Layer 1 (soft halo),
# aligned to the hull normal in view space, sampled from authored RTX 5080 Cycles atlases (RULEBOOK 6.9a),
# using a smooth sin(PI * t) comfort envelope (zero hard peak).
# style: 0 Directorate strobe, 1 Sunward furnace beacon, 2 Hullbreaker work lamp,
#        3 Glasswright prism glint, 4 Eclipse null lamp, 5 Chorus flank glow.
const IDLE_MOTION := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform float gate = 1.0;
// Issue 3157 (RULEBOOK 6.9a): authored RTX 5080 Cycles OPTIX atlases for running-light cores, halos, beacons and rings.
uniform sampler2D lamp_atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D lamp_thick : filter_linear, repeat_disable;
uniform sampler2D heat_atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D ring_atlas : source_color, filter_linear, repeat_disable;
varying vec2 vUv;
varying vec4 vCol;
varying vec4 vInfo;
varying vec4 vStyle;
vec4 idle_tile(sampler2D tex, vec2 tile, vec2 local_uv) {
	if (local_uv.x < 0.0 || local_uv.x > 1.0 || local_uv.y < 0.0 || local_uv.y > 1.0) {
		return vec4(0.0);
	}
	vec2 pad = clamp(local_uv, vec2(0.015), vec2(0.985));
	return texture(tex, (tile + pad) * 0.25);
}
float idle_luma(vec4 c) {
	return max(max(c.r, c.g), c.b) * c.a;
}
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	float age = pAge(a, a4.x);
	float life = max(a1.w, 1e-3);
	vUv = vec2(0.0); vCol = vec4(0.0); vInfo = vec4(0.0); vStyle = vec4(0.0);
	if (a < 0.0 || age >= life || gate <= 0.0 || a2.a <= 0.0) {
		""" + HIDE + """
	} else {
		float t = age / life;
		float g = sqrt(t);
		float size = mix(a3.x, a3.y, g);
		float layer = a3.z;
		float sd = fract(a3.w);
		vec3 c = (MODEL_MATRIX * vec4(a0.xyz, 1.0)).xyz;
		vec4 vp = VIEW_MATRIX * vec4(c, 1.0);
		// Keep the same 10 px comfort floor and dimming curve as SPRITE kind 18.
		float mn = px_world(10.0, -vp.z, PROJECTION_MATRIX);
		float boost = 1.0;
		if (size < mn) {
			float gf = mn / max(size, 1e-5);
			boost = clamp(spow(gf, -1.2), 0.03, 1.0);
			size = mn;
		}
		// Align +y of the piece to the ship's local surface normal projected into view space.
		vec3 nw = (MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz;
		vec2 sv = (VIEW_MATRIX * vec4(nw, 0.0)).xy;
		float sl = length(sv);
		vec2 up_ax = sl > 1e-3 ? sv / sl : vec2(0.0, 1.0);
		vec2 rt_ax = vec2(up_ax.y, -up_ax.x);
		vec2 q = rt_ax * VERTEX.x + up_ax * VERTEX.y;
		vp.xy += q * size;
		POSITION = PROJECTION_MATRIX * vp;
		vUv = VERTEX.xy * 2.0;
		vCol = vec4(a2.rgb, a2.a * gate * boost);
		vInfo = vec4(t, layer, sd, age);
		vStyle = vec4(a4.y, a4.z, a4.w, 0.0);
	}
}
void fragment() {
	vec2 p = vUv;
	float r = length(p);
	if (r > 1.0) { discard; }
	float t = vInfo.x;
	float layer = vInfo.y;
	float seed = vInfo.z;
	float I = vCol.a;
	int st = int(vStyle.x + 0.5);
	float still = vStyle.y;
	float slot = vStyle.z;
	float env = sin(3.14159265 * t) * I;
	float ang = atan(p.y, p.x);
	vec3 add = vec3(0.0);
	// Issue 3157 (RULEBOOK 6.9a): running lights sampled from authored Cycles optical atlases. Layer 0 is the lamp's
	// hot core, layer 1 its soft halo; each faction samples its own optical profile so the lights read as that fleet's
	// fittings, never as an untextured analytic blob.
	vec2 uv_core = p * 0.44 + 0.5;
	vec4 core_c = idle_tile(lamp_atlas, vec2(0.0, 0.0), uv_core);
	vec4 core_t = idle_tile(lamp_thick, vec2(0.0, 0.0), uv_core);
	float core = clamp(idle_luma(core_c) * 0.72 + core_t.r * core_c.a * 0.48, 0.0, 1.0);
	vec2 uv_halo = p * 0.18 + 0.5;
	vec4 halo_c = idle_tile(lamp_atlas, vec2(0.0, 0.0), uv_halo);
	vec4 halo_t = idle_tile(lamp_thick, vec2(1.0, 0.0), p * 0.24 + 0.5);
	float halo = clamp(idle_luma(halo_c) * 0.70 + halo_t.b * halo_t.a * 0.30, 0.0, 1.0);
	vec3 hot = mix(vCol.rgb, vec3(1.0), 0.55);
	if (st == 0) {
		// Meridian Directorate navigation strobe: a crisp white-blue optical point with a thin level lens glint.
		vec4 gl_c = idle_tile(lamp_atlas, vec2(0.0, 0.0), vec2(0.5 + p.x * 0.14, 0.5 + p.y * 1.45));
		float glint = idle_luma(gl_c);
		add = layer < 0.5 ? (hot * core * 1.3) * env : (vCol.rgb * (halo * 0.35 + glint * 0.65)) * env;
	} else if (st == 1) {
		// Sunward furnace beacon: warm round Cycles ember lamp from heat_atlas, amber optical halo.
		vec2 uv_f = p * 0.32 + 0.5;
		vec4 f0 = idle_tile(heat_atlas, vec2(0.0, 0.0), uv_f);
		vec4 f1 = idle_tile(heat_atlas, vec2(1.0, 0.0), uv_f);
		float fb = 0.5 + 0.5 * sin(scene_t * 1.4 + seed * 6.2831853);
		vec4 fc = mix(f0, f1, fb);
		float f_core = clamp(idle_luma(fc) * 0.85 + core * 0.35, 0.0, 1.0);
		vec3 warm = mix(vCol.rgb, vec3(1.0, 0.86, 0.62), 0.5);
		add = layer < 0.5 ? (warm * f_core * 1.25) * env : (vCol.rgb * (halo * 0.40 + fc.a * 0.18)) * env;
	} else if (st == 2) {
		// Hullbreaker work lamp: rough sputtering lamp cycling across irregular baked heat_atlas frames.
		vec2 uv_w = p * 0.30 + 0.5;
		float sp_ph = fract(scene_t * 0.42 + seed * 3.17) * 4.0;
		float fi0 = floor(sp_ph);
		float fi1 = mod(fi0 + 1.0, 4.0);
		vec4 w0 = idle_tile(heat_atlas, vec2(fi0, 1.0), uv_w);
		vec4 w1 = idle_tile(heat_atlas, vec2(fi1, 1.0), uv_w);
		vec4 wc = mix(w0, w1, fract(sp_ph));
		float sp = 0.62 + 0.52 * idle_luma(idle_tile(heat_atlas, vec2(fi0, 2.0), vec2(0.5 + 0.12 * sin(scene_t * 1.9 + seed * 9.0), 0.5)));
		float w_core = clamp(idle_luma(wc) * 0.78 + core * 0.40, 0.0, 1.0);
		add = layer < 0.5 ? (hot * w_core * 1.2 * sp) * env : (vCol.rgb * (halo * 0.36 + wc.a * 0.14) * sp) * env;
	} else if (st == 3) {
		// Glasswright prism glint: four-point crossed optical diffraction star from lamp_atlas, pale rainbow halo.
		float sx = idle_luma(idle_tile(lamp_atlas, vec2(0.0, 0.0), vec2(0.5 + p.x * 0.18, 0.5 + p.y * 1.25)));
		float sy = idle_luma(idle_tile(lamp_atlas, vec2(0.0, 0.0), vec2(0.5 + p.x * 1.25, 0.5 + p.y * 0.18)));
		float s4 = clamp(sx + sy, 0.0, 1.2);
		float hue = fract(ang / 6.2831853 + r * 0.6 + seed);
		vec3 prism = clamp(abs(fract(hue + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
		vec3 pale = mix(vCol.rgb, mix(vec3(0.95), prism, 0.42), 0.5);
		add = layer < 0.5 ? (hot * (core * 1.1 + s4 * 0.75)) * env : (pale * halo * 0.42) * env;
	} else if (st == 4) {
		// Eclipse null lamp (R372 all violet): a dim violet optical point inside a thin dark-violet baked ring.
		vec3 v_deep = vec3(vCol.r * 0.72, vCol.g * 0.45, max(vCol.b, vCol.r * 1.15));
		vec3 v_pale = mix(vCol.rgb, vec3(0.86, 0.74, 1.0), 0.45);
		vec2 uv_ring = p * 0.36 + 0.5;
		vec4 r0 = idle_tile(ring_atlas, vec2(1.0, 1.0), uv_ring);
		vec4 r1 = idle_tile(ring_atlas, vec2(2.0, 1.0), uv_ring);
		float ring = idle_luma(mix(r0, r1, t * 0.65));
		add = layer < 0.5 ? (v_pale * core * 1.1) * env : (v_deep * (ring * 0.62 + halo * 0.15)) * env;
	} else {
		// Chorus flank glow: a soft living lamp (no white-hot core), the halo veined from baked organic filaments.
		float ca = cos(seed * 6.2831853 + t * 0.35);
		float sa = sin(seed * 6.2831853 + t * 0.35);
		vec2 rp = vec2(p.x * ca - p.y * sa, p.x * sa + p.y * ca);
		vec2 uv_v = rp * 0.34 + 0.5;
		vec4 v0 = idle_tile(lamp_atlas, vec2(0.0, 2.0), uv_v);
		vec4 v1 = idle_tile(lamp_atlas, vec2(1.0, 2.0), uv_v);
		float veins = clamp(idle_luma(mix(v0, v1, t)), 0.0, 1.0);
		float soft = idle_luma(idle_tile(lamp_atlas, vec2(1.0, 0.0), p * 0.26 + 0.5));
		add = layer < 0.5 ? (vCol.rgb * soft * 1.1) * env : (vCol.rgb * (halo * 0.28 + veins * 0.58)) * env;
	}
	float win = 1.0 - r * r;
	add *= win * win;
	ALBEDO = clamp(add * fx_gain, 0.0, 512.0);
	ALPHA = 0.0;
}
"""

# Camera-facing textured heads and tails. a3 = (length or blur seconds, width, drag, kind).
# See StreakKind in fx.gd. NULL_SLUG uses its own shader, leaving its old branch here unused.
const STREAK_VERTEX := """
uniform float gate = 1.0;
uniform sampler2D kit_tail : filter_linear, repeat_disable;
varying vec2 vUv;
varying vec3 vCol;
varying float vK;
varying float vU;
varying float vGlass;
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	// Keep a scheduled null shot's first sample when float clock rounding
	// places it a few microseconds before zero. The life still excludes f2.
	if (int(a3.w + 0.5) == 5 && a > -0.0001) { a = max(a, 0.0); }
	float age = pAge(a, a4.x);
	float life = a1.w;
	vUv = vec2(0.0); vCol = vec3(0.0); vK = 0.0; vU = 0.0; vGlass = 0.0;
	if (a < 0.0 || age >= life || (a4.x < 0.0 && scene_t >= -a4.x) || gate <= 0.0) {
		""" + HIDE + """
	} else {
		vec3 v = a1.xyz;
		float sp = max(length(v), 1e-4);
		vec3 dir = v / sp;
		float dr = a3.z;
		int k = int(a3.w + 0.5);
		vec3 head; vec3 tail; float fade = 1.0; float u = age / life;
		if (k == 8) {
			// Evaluate both ends on the same drag curve. No gravity or bounce.
			float shutter = a3.x * mix(1.0, 0.37, u) * mix(1.0, 0.52, a4.y);
			float last = max(0.0, age - shutter);
			head = a0.xyz + pDisp(v, dr, 0.0, age);
			tail = a0.xyz + pDisp(v, dr, 0.0, last);
			dir = snorm(v);
			fade = mix(1.0, 0.62, fx_calm) * spow(1.0 - u, 1.5);
		} else if (k == 6) {
			float e = exp(-dr * age);
			head = a0.xyz + pDisp(v, dr, 0.0, age);
			head.y -= 1.2 * age * age;
			dir = snorm(v * e + vec3(0.0, -2.4 * age, 0.0));
			float L = max(a3.x * sp * e, 0.05);
			tail = head - dir * L;
			fade = (1.0 - u) * (1.0 - u);
		} else if (k == 3) {
			tail = a0.xyz;
			head = a0.xyz + dir * a3.x * (0.35 + 0.65 * sqrt(u));
			fade = spow(1.0 - u, 1.5);
		} else if (k == 5) {
			// Two-frame travelling tracer, never a persistent full-path line.
			float travel = clamp((age + 1.0 / 60.0) / life, 0.0, 1.0);
			head = a0.xyz + dir * a3.x * travel;
			tail = head - dir * min(3.0, a3.x);
			fade = 1.0;
		} else {
			float tr = sp * age + 0.5 * a4.y * age * age;
			if (a4.x < 0.0) { tr = min(tr, sp * life); }
			head = a0.xyz + dir * tr;
			tail = head - dir * min(a3.x, tr);
		}
		head = (MODEL_MATRIX * vec4(head, 1.0)).xyz;
		tail = (MODEL_MATRIX * vec4(tail, 1.0)).xyz;
		vec3 wdir = snorm((MODEL_MATRIX * vec4(dir, 0.0)).xyz);
		float dv = max(-(VIEW_MATRIX * vec4(0.5 * (head + tail), 1.0)).z, 0.01);
		if (k == 8) {
			// Lay out hull sparks in view space so their width survives foreshortening.
			vec3 h = (VIEW_MATRIX * vec4(head, 1.0)).xyz;
			vec3 t = (VIEW_MATRIX * vec4(tail, 1.0)).xyz;
			float frame_ratio = VIEWPORT_SIZE.y / 1080.0;
			float pixel = frame_world(1.0, dv, PROJECTION_MATRIX, VIEWPORT_SIZE.y);
			vec4 hc = PROJECTION_MATRIX * vec4(h, 1.0);
			vec4 tc = PROJECTION_MATRIX * vec4(t, 1.0);
			vec2 projected = (hc.xy / max(hc.w, 1e-4) - tc.xy / max(tc.w, 1e-4)) * VIEWPORT_SIZE * 0.5;
			float len = length(projected);
			vec2 screen_motion = (VIEW_MATRIX * vec4(wdir, 0.0)).xy;
			float motion_length = length(screen_motion);
			vec2 axis = vec2(1.0, 0.0);
			if (len > 1e-3) {
				axis = projected / len;
			} else if (motion_length > 1e-5) {
				axis = screen_motion / motion_length;
			}
			float form = clamp(a3.x * 6.5, 0.0, 1.0);
			float glass = a4.y;
			float length_floor = max(a4.w, mix(mix(5.0, 9.0, form), 4.2, glass));
			float cap_px = max(length_floor, mix(mix(20.0, 42.0, form), 15.0, glass)) * frame_ratio;
			if (len > cap_px) {
				float ratio = cap_px / len;
				float f = ratio * hc.w / max(tc.w * (1.0 - ratio) + ratio * hc.w, 1e-4);
				t = mix(h, t, clamp(f, 0.0, 1.0));
			}
			float min_len = max(2.5 * pixel, px_world(length_floor, dv, PROJECTION_MATRIX));
			t.xy -= axis * max(min_len - min(len, cap_px) * pixel, 0.0);
			float mask_floor = max(3.0 * pixel, px_world(max(3.8, a4.z), dv, PROJECTION_MATRIX));
			float width = clamp(a3.y * 2.8, mask_floor, max(mask_floor, 11.0 * pixel * frame_ratio));
			vec3 p = mix(t, h, VERTEX.x);
			p.xy += vec2(-axis.y, axis.x) * VERTEX.y * width;
			vUv = VERTEX.xy;
			vK = a3.w;
			vU = u;
			vGlass = glass;
			vCol = a2.rgb * a2.a * fade * clamp(gate, 0.0, 1.0);
			POSITION = PROJECTION_MATRIX * vec4(p, 1.0);
		} else {
			// Kit floors describe the whole mask quad, including its soft halo.
			// The separate projected-length cap below uses actual framebuffer pixels.
			float wf = k == 4 || k == 10 || k == 11 ? 7.0 : (k == 5 ? 22.0 : (k == 0 || k == 9 || k == 12 ? 8.0 : 6.0));
			float lf = (k == 0 || k == 4 || k == 5 || k >= 9) ? 14.0 : 5.0;
			// round 2: a4.z and a4.w carry this streak's own width and length floors (pixels), for fatter tracer cores and
			// bolder flight streaks; a line grown to its own floor dims only as f^-0.3
			bool own = a4.z > wf;
			wf = max(wf, a4.z);
			lf = max(lf, a4.w);
			float sw = a3.y;
			float bw = 1.0;
			float wmin = max(px_world(wf, dv, PROJECTION_MATRIX), frame_world(5.0, dv, PROJECTION_MATRIX, VIEWPORT_SIZE.y));
			if (sw < wmin) {
				bw = clamp(spow(wmin / max(sw, 1e-5), -0.15), 0.05, 1.0);
				sw = wmin;
		}
		float lmin = px_world(lf, dv, PROJECTION_MATRIX);
		if (lf > 0.0 && length(head - tail) < lmin) {
			tail = head - wdir * lmin;
		}
		// Cap projected head-to-tail distance, including perspective. The cap is in 1080-line pixels like the width
		// and length floors (issue 1211: it was raw pixels, so 4K streaks were half length), it never clips the streak's
		// own length floor (the macro shell asks 26), and it holds with fx_px disabled.
		float cap_px = max(k == 4 || k == 10 || k == 11 ? 32.0 : (k == 5 ? 26.0 : (k == 0 || k == 9 || k == 12 ? 22.0 : 16.0)), lf) * (VIEWPORT_SIZE.y / 1080.0);
		vec4 hc = PROJECTION_MATRIX * VIEW_MATRIX * vec4(head, 1.0);
		vec4 tc = PROJECTION_MATRIX * VIEW_MATRIX * vec4(tail, 1.0);
		float projected = length((hc.xy / max(hc.w, 0.0001) - tc.xy / max(tc.w, 0.0001)) * VIEWPORT_SIZE * 0.5);
		if (projected > cap_px) {
			float ratio = cap_px / projected;
			float f = ratio * hc.w / max(tc.w * (1.0 - ratio) + ratio * hc.w, 0.0001);
			tail = mix(head, tail, clamp(f, 0.0, 1.0));
		}
		vec3 mid = 0.5 * (head + tail);
		vec3 wd = snorm(head - tail);
		vec3 side = snorm(cross(wd, CAMERA_POSITION_WORLD - mid));
		vec3 p = mix(tail, head, VERTEX.x) + side * VERTEX.y * sw;
		vUv = VERTEX.xy;
		vK = a3.w;
		vU = u;
		vCol = a2.rgb * a2.a * fade * bw * clamp(gate, 0.0, 1.0);
		if (k >= 9 && k <= 12) {
			vec3 h = (VIEW_MATRIX * vec4(head, 1.0)).xyz;
			vec3 t = (VIEW_MATRIX * vec4(tail, 1.0)).xyz;
			float pixel = frame_world(1.0, dv, PROJECTION_MATRIX, VIEWPORT_SIZE.y);
			vec4 hc = PROJECTION_MATRIX * vec4(h, 1.0);
			vec4 tc = PROJECTION_MATRIX * vec4(t, 1.0);
			vec2 projected = (hc.xy / max(hc.w, 1e-4) - tc.xy / max(tc.w, 1e-4)) * VIEWPORT_SIZE * 0.5;
			float screen_length = length(projected);
			vec2 screen_motion = (VIEW_MATRIX * vec4(wdir, 0.0)).xy;
			float motion_length = length(screen_motion);
			vec2 axis = vec2(1.0, 0.0);
			if (screen_length > 1e-3) {
				axis = projected / screen_length;
			} else if (motion_length > 1e-5) {
				axis = screen_motion / motion_length;
			}
			t.xy -= axis * max(lmin - screen_length * pixel, 0.0);
			vec3 view_pos = mix(t, h, VERTEX.x);
			view_pos.xy += vec2(-axis.y, axis.x) * VERTEX.y * sw;
			POSITION = PROJECTION_MATRIX * vec4(view_pos, 1.0);
		} else {
			POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(p, 1.0));
		}
		}
	}
}
"""

const STREAK := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform sampler2D w2_flow : filter_linear, repeat_enable;
uniform float bolt_heat = 0.0;   // issue 4352: a heavy round cools from a white nose into its own colour
""" + STREAK_VERTEX + WEAPON_MASKS.STREAK + """
void fragment() {
	int k = int(vK + 0.5);
	if (k == 8) {
		// Analytic coverage of a tapered trail and rounded hot head. The small
		// halo is confined to the head; the rest is a crisp cooling thread.
		float x = vUv.x;
		float radius = mix(0.026, 0.19, sqrt(clamp(x, 0.0, 1.0)));
		// Same spark, tighter faceted head on crystal instead of a glowing wire.
		float facet = max(0.015, 0.27 * (1.0 - abs(x - 0.79) * 4.5));
		radius = mix(radius, facet, vGlass);
		// A slight curl in the cooling mask leaves the head and motion axis untouched.
		float curl = sin(x * 3.14159265) * 0.045 * vU * (1.0 - vGlass);
		float y = abs(vUv.y - curl);
		float edge_aa = clamp(fwidth(vUv.y) * 0.62, 0.012, 0.29);
		float head = 1.0 - smoothstep(0.84, 0.995, x);
		float thread = (1.0 - smoothstep(radius - edge_aa, radius + edge_aa, y)) * smoothstep(0.015, 0.68, x) * head;
		float heat = 1.0 - smoothstep(0.06, 0.72, vU);
		float white = heat * smoothstep(0.50, 0.96, x) * mix(0.62, 0.96, vGlass);
		float energy = max(vCol.r, max(vCol.g, vCol.b));
		float halo_x = (x - 0.86) * 2.1;
		float halo = exp(-13.0 * halo_x * halo_x - 17.0 * y * y) * head * heat * 0.13;
		vec3 cool = vCol * mix(0.65, 1.0, heat);
		vec3 core = mix(cool, vec3(energy), white);
		vec3 edge = mix(cool, cool.brg * 0.24 + cool * 0.76, vGlass * smoothstep(0.06, 0.2, y));
		ALBEDO = clamp((mix(core, edge, smoothstep(0.045, 0.22, y)) * thread + edge * halo) * fx_gain, 0.0, 512.0);
	} else if (k >= 9 && k <= 12) {
		// Issue 3130: saturated faction 3-zone bolt (core + turbulent sheath + ionized wake) strictly gated by w2_flow
		vec2 bolt = bolt_streak(vUv, k, vU);
		vec4 wf = texture(w2_flow, vec2(vUv.x * 2.8 - scene_t * 4.2, vUv.y * 0.65 + 0.5));
		float peak = max(vCol.r, max(vCol.g, vCol.b));
		vec3 hot = mix(vCol, vec3(peak), 0.42);
		vec3 prism_split = mix(vec3(0.32, 0.86, 1.0), vec3(0.82, 0.46, 1.0), smoothstep(-0.35, 0.35, vUv.y));
		vec3 sheath = k == 11 ? mix(vCol * vec3(0.76, 0.92, 1.0), prism_split * peak, 0.48) : vCol;
		float core_w = clamp(wf.r * 0.45 + wf.g * 0.22, 0.0, 0.48);
		float sheath_w = clamp(mix(wf.g * 0.32 + wf.b * 0.26, wf.r * 0.34 + wf.g * 0.22, smoothstep(0.55, 0.92, vUv.x)), 0.0, 0.42);
		float live = bolt_heat * (1.0 - fx_calm);
		if (live > 0.0) {
			float nose = smoothstep(0.62, 0.95, vUv.x);
			float wake = 1.0 - smoothstep(0.25, 0.80, vUv.x);
			hot = mix(hot, vec3(peak), nose * 0.85 * live);
			sheath = mix(sheath, sheath * sheath / max(peak, 0.001), wake * 0.55 * live);
			core_w *= 1.0 + 0.35 * nose * live;
		}
		ALBEDO = clamp((hot * bolt.x * core_w + sheath * bolt.y * sheath_w) * fx_gain, 0.0, 512.0);
	} else {
		// The baked tail is displaced across its quad to curve the cooling
		// history. The hot head stays on the true ballistic position.
		if (k != 0 && k != 3 && k != 4 && k != 6) { discard; }
		float bend = (k == 6) ? sin(vUv.x * 3.14159265) * 0.18 : 0.0;
		vec2 uv = vec2(vUv.x, vUv.y + 0.5 + bend);
		vec3 mask = texture(kit_tail, uv).rgb;
		float crawl = 0.85 + 0.15 * sin(vUv.x * 23.0 - scene_t * 19.0);
		vec3 hot = mix(vCol, vec3(length(vCol)), 0.68);
		vec3 c = hot * mask.r * 0.7 + vCol * (mask.g * 0.8 + mask.b * 0.65) * crawl;
		if (k == 4) {
			// Las keeps its hard dart identity, with an irregular scrolling core.
			float x = abs(vUv.y * 2.0);
			float ends = smoothstep(0.0, 0.13, vUv.x) * (1.0 - smoothstep(0.90, 1.0, vUv.x));
			c += (hot * exp(-x*x*12.0) * 0.18 + vCol * exp(-x*x*2.8) * 0.22) * ends * crawl;
		} else if (k == 3) {
			c *= 0.65 + 0.35 * sin(vUv.x * 13.0 - scene_t * 8.0);
		}
		ALBEDO = clamp(c * fx_gain, 0.0, 512.0);
	}
}
"""

const ORDNANCE_CORONA := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + WEAPON_MASKS.SOLAR + """
uniform vec3 tint = vec3(1.0);
uniform float seed = 0.0;
void vertex() {
	vec3 centre = (VIEW_MATRIX * MODEL_MATRIX[3]).xyz;
	float size = 4.6 * length(MODEL_MATRIX[0].xyz);
	size = max(size, px_world(26.0, -centre.z, PROJECTION_MATRIX));
	POSITION = PROJECTION_MATRIX * vec4(centre + vec3(VERTEX.xy * size, 0.0), 1.0);
}
void fragment() {
	float wisps = solar_wisps(UV * 2.0 - 1.0, scene_t, seed);
	ALBEDO = tint * wisps * fx_gain * mix(0.9, 0.58, fx_calm);
}
"""

# Oriented rings. a1 = (normal, life); a3 = (size0, size1, kind, seed); a4 = (period, speed, drag, 0).
# See RingKind in fx.gd.
const RING_RIFT_ARCH := 11
const RING_RIFT_SCAN := 12
const RING := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + ("\nconst int RING_RIFT_ARCH = %d;\nconst int RING_RIFT_SCAN = %d;\n" % [RING_RIFT_ARCH, RING_RIFT_SCAN]) + """
varying vec2 vUv;
varying vec4 vCol;
varying vec4 vInfo;
bool is_rift_ring(int k) {
	return k >= 7 && k <= RING_RIFT_SCAN;
}
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	float age = pAge(a, a4.x);
	float life = a1.w;
	vUv = vec2(0.0); vCol = vec4(0.0); vInfo = vec4(0.0);
	if (a < 0.0 || age >= life) {
		""" + HIDE + """
	} else {
		float t = age / life;
		vec3 n = snorm(a1.xyz);
		float dr = a4.z;
		float tr = dr > 0.0 ? a4.y * (1.0 - exp(-dr * age)) / dr : a4.y * age;
		vec3 c = a0.xyz + n * tr;
		vec3 up = abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 t1 = snorm(cross(n, up));
		vec3 t2 = cross(n, t1);
		float g = a3.z < 0.5 ? 1.0 - spow(1.0 - t, 2.0) : 1.0 - spow(1.0 - t, 3.0);
		float size = mix(a3.x, a3.y, g);
		int rk = int(a3.z + 0.5);
		if (rk == 6) {
			// Tilt the facet plane a little so its edges still read from the side.
			t2 = snorm(t2 + n * 0.32);
			float dv = max(-(VIEW_MATRIX * (MODEL_MATRIX * vec4(c, 1.0))).z, 0.01);
			// Floor only the widest point at 36 pixels. Charges and moving fronts keep their size curve at range.
			float profile = size / max(max(a3.x, a3.y), 1e-4);
			size = max(size, px_world(36.0 * profile, dv, PROJECTION_MATRIX));
		}
		// F3: shock fronts, soft pops and pale shock rings keep at least 12 px across (1080 lines), dimming as they grow
		float rb = 1.0;
		if ((rk >= 1 && rk <= 3) || is_rift_ring(rk)) {
			// round 2: a4.w is this ring's own final size in pixels (kill shock rings, shield ripples): the floor grows with
			// the ring's own easing (15% to 100% of it), so a far ring still visibly expands; grown to it, it dims as f^-0.5
			float dv = max(-(VIEW_MATRIX * (MODEL_MATRIX * vec4(c, 1.0))).z, 0.01);
			float mn = px_world(12.0, dv, PROJECTION_MATRIX);
			if (a4.w > 12.0) { mn = max(mn, px_world(a4.w, dv, PROJECTION_MATRIX) * mix(0.15, 1.0, g)); }
			if (size < mn) {
				rb = clamp(spow(mn / max(size, 1e-5), a4.w > 12.0 ? -0.5 : -1.0), 0.05, 1.0);
				size = mn;
			}
		}
		vec3 p = c + (t1 * VERTEX.x + t2 * VERTEX.y) * size;
		POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * (MODEL_MATRIX * vec4(p, 1.0)));
		vUv = VERTEX.xy * 2.0;
		vCol = vec4(a2.rgb, a2.a * rb);
		vInfo = vec4(t, a3.z, a3.w, age);
	}
}
void fragment() {
	float t = vInfo.x; float seed = vInfo.z; float age = vInfo.w; int k = int(vInfo.y + 0.5);
	vec2 p = vUv;
	float r = length(p);
	if (r > 1.0) { discard; }
	float ang = atan(p.y, p.x);
	vec3 add = vec3(0.0); vec3 base = vec3(0.0); float alpha = 0.0;
	if (k == 6) {
		// Two bevel edges on a hexagon, not a round bead or a screen lens.
		vec2 a = abs(p);
		float facet = max(a.y, dot(a, vec2(0.8660254, 0.5)));
		float aa = clamp(fwidth(facet) * 0.55, 0.018, 0.12);
		float face = 1.0 - smoothstep(0.035, 0.035 + aa, abs(facet - 0.68));
		float bevel = 1.0 - smoothstep(0.014, 0.014 + aa, abs(facet - 0.79));
		vec3 prism = mix(vec3(0.34, 0.83, 1.0), vec3(0.82, 0.48, 1.0), smoothstep(-0.7, 0.7, p.x));
		float envelope = smoothstep(0.0, mix(0.15, 0.28, fx_calm), t) * (1.0 - smoothstep(0.54, 1.0, t));
		add = (vCol.rgb * face * 0.72 + prism * bevel * 0.48) * envelope * vCol.a;
	} else if (k == 0) {
		float n = fbm(vec2(ang * 1.6 + seed * 7.0, r * 3.0 + age * 0.3));
		float w = 0.15 + 0.12 * t;
		float rq = (r - 0.62) / w;
		float rg = exp(-rq * rq);
		float dens = rg * (0.55 + 0.9 * n);
		alpha = clamp(dens, 0.0, 1.0) * vCol.a * smoothstep(0.0, 0.05, t) * spow(1.0 - t, 1.4);
		base = vCol.rgb * (0.75 + 0.5 * n);
		add = vec3(1.0, 0.45, 0.1) * spow(1.0 - t, 10.0) * alpha * 2.0;
	} else if (k == 1) {
		// a shock front of hot gas, broken into arcs and soft (r4 review: a thin neon circle read as a cartoon)
		float d1 = (r - 0.93) / (0.04 + 0.03 * t);
		float d2 = (r - 0.8) / 0.14;
		float rg = exp(-d1 * d1) * 0.9 + exp(-d2 * d2) * 0.25;
		float n = smoothstep(0.3, 0.75, fbm(vec2(ang * 3.0 + seed * 5.0, t * 2.0 + r * 2.0))) * 1.3;
		vec3 col = mix(vec3(1.0, 0.85, 0.65), vCol.rgb, sqrt(t));
		add = col * rg * n * spow(1.0 - t, 1.5) * vCol.a;
	} else if (k == 2) {
		float d1 = (r - 0.9) / 0.08;
		add = vCol.rgb * exp(-d1 * d1) * sin(3.14159 * t) * vCol.a + vCol.rgb * exp(-r * r * 3.0) * 0.15 * sin(3.14159 * t) * vCol.a;
	} else if (k == 3) {
		float d1 = (r - 0.93) / 0.03;
		add = vCol.rgb * exp(-d1 * d1) * spow(1.0 - t, 2.0) * vCol.a;
	} else if (is_rift_ring(k)) {
		// Shared rift/pulse edge: contour, soft membrane and a slow moving filament on the same plane.
		float d = r;
		float gaps = 1.0;
		if (k == RING_RIFT_ARCH) {
			// Sunward's pointed double arch.
			d = length(vec2(p.x * 1.45, p.y)) + 0.24 * abs(p.x);
		} else if (k == RING_RIFT_SCAN) {
			// Meridian's interrupted six-sided scan.
			float sector = mod(ang + 0.523599, 1.047198) - 0.523599;
			d = r * cos(sector) * 1.16;
			gaps = 0.12 + 0.88 * smoothstep(0.025, 0.075, 0.523599 - abs(sector));
		} else if (k == 7) {
			// Ashfall's uneven furnace vents, not a clean ring.
			d = r + 0.09 * sin(ang * 5.0 + seed * 2.0) + 0.036 * sin(ang * 11.0);
			gaps = 0.16 + 0.84 * smoothstep(-0.35, 0.16, sin(ang * 3.0 + 1.3));
		} else if (k == 8) {
			// Chorus's soft breathing lobes.
			d = r + 0.085 * cos(ang * 5.0 - t * 2.0) + 0.045 * sin(ang * 3.0 + t * 3.0);
		} else if (k == 9) {
			// Glasswrights' pale, crisp beveled facets.
			d = max(abs(p.x), abs(p.y)) + min(abs(p.x), abs(p.y)) * 0.72;
		} else {
			// Eclipse's paired fold slits.
			d = length(vec2(p.x * 2.7, p.y));
			gaps = 0.35 + smoothstep(0.08, 0.22, abs(p.x)) * 0.65;
		}
		float edge = d - 0.75;
		float core = exp(-spow(abs(edge) / (k == 8 ? 0.067 : 0.031), 2.0));
		float sheath = exp(-spow(abs(edge) / 0.14, 2.0));
		float thread = exp(-spow(abs(d - 0.60) / 0.031, 2.0));
		float flow = 0.60 + 0.40 * cos(ang * 2.0 - t * 4.0 + seed);
		float f = smoothstep(0.0, 0.22, t) * (1.0 - smoothstep(0.38, 1.0, t));
		add = vCol.rgb * (core * gaps * flow + sheath * 0.24 + thread * gaps * 0.27) * f * vCol.a;
	} else {
		// a ring of hex cells that flies apart (shield shatter)
		vec2 q = p * 7.0;
		vec2 h = vec2(q.x * 1.1547, q.y + q.x * 0.57735);
		vec2 f = fract(h) - 0.5;
		float cell = max(abs(f.x), abs(f.y));
		float edge = smoothstep(0.38, 0.5, cell);
		float id = h21(floor(h) + seed);
		float ringm = exp(-spow((r - (0.4 + 0.55 * t + id * 0.1)) / 0.18, 2.0));
		float live = step(id, 1.0 - t * 0.9);
		add = vCol.rgb * (edge * 1.6 + 0.25) * ringm * live * spow(1.0 - t, 1.2) * vCol.a;
	}
	ALBEDO = clamp(base * alpha + add * fx_gain, 0.0, 512.0);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""

const RING_HARMONIC := 6   # crystalline pulse (5 retired, issue 2669)

# Ribbons along a straight line: plumes, beams, arcs. VERTEX = (s along 0..1, side -0.5..0.5).
# a0 = (origin, kind); a1 = (dir, length); a2 = (colour, intensity); a3 = (width0, width1, seed, 0);
# a4 = (tStart, life, period, 0)
# See RibbonKind in fx.gd. The weapon beams share a separate fragment recipe.
const RIB_LANCE := 2
const RIB_ION := 5
const RIB_PULSAR := 7
const RIB_NEEDLE := 8
const RIB_NULL_LANCE := 11
const RIBBON := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform float gate = 1.0;
uniform sampler2D kit_flow : filter_linear, repeat_enable;
uniform sampler2D w2_flow : filter_linear, repeat_enable;
uniform sampler2D plume_fields : filter_linear_mipmap, repeat_disable;
#ifdef NULL_LANCE
uniform vec3 eclipse_sheath;
uniform vec3 eclipse_core;
#endif
varying float vPixels;
uniform float lenk = 1.0;
uniform bool engine_plume = false;
uniform vec4 plume_ramp[4]; // issue 4154: the drive's colour from bell to tip, rgb and where along the burn it sits
uniform float plume_style = 0.0;
uniform float throttle_k = 1.0;
varying vec4 vCol;
varying vec3 vInfo;
varying vec2 vInfo2;
varying float vSide;
varying vec2 vAge;
vec3 drive_ramp(float s) {
	vec3 c = mix(plume_ramp[0].rgb, plume_ramp[1].rgb, smoothstep(plume_ramp[0].a, plume_ramp[1].a, s));
	c = mix(c, plume_ramp[2].rgb, smoothstep(plume_ramp[1].a, plume_ramp[2].a, s));
	return mix(c, plume_ramp[3].rgb, smoothstep(plume_ramp[2].a, plume_ramp[3].a, s));
}
bool layered_beam(int k) {
	return k == 2 || k == 5 || k == 7 || k == 8 || k == 11;
}
float beam_taper(float s, int k) {
	return k == 2 ? mix(1.0, 0.54, s) : 1.0;
}
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a4.x;
	float age = pAge(a, a4.z);
	vPixels = 1.0; vCol = vec4(0.0); vInfo = vec3(0.0); vInfo2 = vec2(0.0); vSide = 0.0; vAge = vec2(0.0);
	if (a < 0.0 || age >= a4.y || gate <= 0.001) {
		""" + HIDE + """
	} else {
		float s = VERTEX.x;
		int k = int(a0.w + 0.5);
		vec3 dir = snorm(a1.xyz);
		float seed = a3.z;
		float L = a1.w * (k == 0 || k == 3 ? lenk : 1.0);
		if (engine_plume) { L = min(L, a3.x * 5.0); } // Tiny vents can reach the length floor before full burn.
		if (k == 9) { L *= smoothstep(0.0, 0.25, age) * (1.0 - smoothstep(a4.y - 0.25, a4.y, age)); }
		vec3 p = a0.xyz + dir * s * L;
		vec3 up = abs(dir.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 n1 = snorm(cross(dir, up));
		vec3 n2 = cross(n1, dir);
		if (k == 1) {
			p += (n1 * sin(s * 7.0 - scene_t * 1.3 + seed * 6.0) * 0.9 + n2 * sin(s * 5.0 - scene_t * 0.9 + seed * 3.0) * 0.7) * s * s * 2.2;
		}
		if (k == 0 || k == 3) {
			// Issue 3904: a main drive only sways its tail gently; its turbulence is in the authored burn, and an 18 Hz
			// whip of a ribbon now 1.7x wider would read as jitter.
			float wob = engine_plume ? 0.10 : 0.5;
			float wspd = engine_plume ? 6.0 : 18.0;
			p += (n1 * (vnoise(vec2(s * 6.0 - scene_t * wspd, seed)) - 0.5) + n2 * (vnoise(vec2(s * 6.0 - scene_t * (wspd - 1.0), seed + 3.0)) - 0.5)) * s * s * a3.x * wob;
		}
		if (k == 6) {
			// lightning: a jagged path that re-strikes every 70 ms, pinned at both ends
			float strike = floor(age / mix(0.07, 0.23, fx_calm));
			float j = (vnoise(vec2(s * 9.0, strike * 3.1 + seed)) - 0.5) * 2.0 + (vnoise(vec2(s * 31.0, strike * 1.7 + seed)) - 0.5) * 0.6;
			float j2 = (vnoise(vec2(s * 8.0 + 4.0, strike * 2.3 + seed)) - 0.5) * 2.0;
			float pin = sin(3.14159 * s);
			p += (n1 * j + n2 * j2) * pin * L * 0.06;
		}
		if (k == 9) {
			// A broad bend runs out to the tip, snaps taut on contact, then curls back.
			// Keep both ends on the firing line while the middle sweeps across it.
			float slack = 1.0 - 0.8 * smoothstep(0.16, 0.25, age) * (1.0 - smoothstep(0.28, 0.57, age));
			float bend = sin(3.14159265 * s) * min(L * 0.18, a3.x * 7.0) * slack;
			float wave = s * 7.0 - age * 12.0 + seed * 6.2831853;
			p += (n1 * sin(wave) + n2 * (0.5 * cos(wave * 0.75))) * bend;
		}
		float w = mix(a3.x, a3.y, s);
		vec3 wp = (MODEL_MATRIX * vec4(p, 1.0)).xyz;
		vec3 wdir = snorm((MODEL_MATRIX * vec4(dir, 0.0)).xyz);
		vec3 side = snorm(cross(wdir, CAMERA_POSITION_WORLD - wp));
		// Screen-resolved hot core and sheath, including at camera 170.
		// Fragment widths below are FWHM in render-target pixels.
		// Doom's wider quad is room for forks, not a wider white trunk.
		float rf = k == 6 ? 64.0 : (k == 8 ? 12.0 : (k == 1 ? 10.0 : ((k == 0 || k == 3) ? 12.0 : 16.0)));
		if (layered_beam(k)) {
			// Padding is independent of the hot width: the thin core does not grow just to make room for its edges.
			rf = k == 5 ? 30.0 : (k == 8 ? 16.0 : (k == 7 ? 22.0 : 28.0));
			rf *= beam_taper(s, k);
			w *= beam_taper(s, k);
		}
		float bw = 1.0;
		float pixel_unit = frame_world(1.0, max(-(VIEW_MATRIX * vec4(wp, 1.0)).z, 0.01), PROJECTION_MATRIX, VIEWPORT_SIZE.y);
		// Project the capped physical diameter before padding the quad.
		float diameter_px = w / max(pixel_unit, 0.00001);
		w = max(w, max(px_world(rf, max(-(VIEW_MATRIX * vec4(wp, 1.0)).z, 0.01), PROJECTION_MATRIX), pixel_unit * rf));
		vPixels = w / max(pixel_unit, 0.00001);
		wp += side * VERTEX.y * w;
		vInfo2 = vec2(L, diameter_px);
		POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
		vSide = VERTEX.y * 2.0;
		vCol = vec4(a2.rgb, a2.a * gate * bw);
		vInfo = vec3(s, a0.w, seed);
		vAge = vec2(age, a4.y);
	}
}

float beam_line(float x, float width) {
	float d = x / width;
	return exp(-d * d);
}

// All widths passed to this recipe are in 1080-line pixels. Fine detail moves on the effect clock,
// and motion is carried along the shot rather than flickering the entire shaft.
vec3 beam_layers(int k, float s, float y, float age, float seed, out float cover) {
	float t = age * mix(1.0, 0.32, fx_calm);
	float length_k = clamp(vInfo2.x / 55.0, 0.35, 2.0);
	float along = s * length_k;
	vec4 wf = texture(w2_flow, vec2(along * 4.5 - t * 3.8 + seed, y * 0.042 + 0.5 + seed));
	float flow = mix(texture(kit_flow, vec2(along * 5.0 - t * 4.2 + seed, y * 0.035 + seed)).g, wf.g, 0.65);
	vec3 tint = vCol.rgb;
	// Issue 3130: preserve faction hue under AgX instead of washing to flat white, paired with a dark-tinted occluding sheath
	vec3 hot = mix(tint, vec3(0.96, 0.97, 1.0), 0.38);
	vec3 dark_sheath = tint * vec3(0.14, 0.11, 0.16);
	float cyl = sqrt(clamp(1.0 - vSide * vSide * 0.72, 0.08, 1.0));
	cover = 0.0;
	if (k == 2 || k == 11) {
		float taper = beam_taper(s, k);
		float twist = along * 35.0 - t * 13.0 + seed * 6.283185;
		float helix = sin(twist);
		float body = 3.2 + 2.0 * flow;
		float channel = 0.8 + 0.2 * sin(along * 120.0 - t * 31.0);
		float centre = 0.55 * helix;
		float core = beam_line(y - centre, 1.25 * taper);
		float braid = beam_line(y + centre * 0.85, 0.90 * taper) * wf.r * 1.25;
		float sheath = beam_line(y, body * taper);
		float filaments = (beam_line(y - helix * body * taper, 0.95)
			+ beam_line(y + helix * body * taper, 0.82) * 0.63) * clamp(flow * 0.65 + wf.r * 0.65, 0.0, 1.35);
		if (k == 11) {
#ifdef NULL_LANCE
			float pinch = 1.8 + sin(s * 3.141593) * (2.2 + flow * 1.1);
			float rails = beam_line(abs(y) - pinch - helix * 0.85, 0.90);
			float nl_flow = clamp(flow * 0.78 + wf.g * 0.36, 0.0, 1.0);
			float nl_core = clamp(wf.r * 0.90 + flow * 0.45, 0.0, 1.25);
			cover = sheath * nl_flow * 0.90;
			return eclipse_sheath * cover + eclipse_core * (rails * 0.85 * nl_core + sheath * nl_flow * 0.32)
				+ mix(tint, hot, 0.4) * (core * channel * 0.86 * nl_core + braid * 0.36);
#endif
		}
		float sheath_flow = clamp(flow * 0.72 + wf.g * 0.36, 0.0, 1.0);
		cover = sheath * sheath_flow * 0.74 * cyl;
		return dark_sheath * cover + hot * (core * channel * 0.92 * clamp(wf.r * 0.85 + flow * 0.45, 0.0, 1.25) + braid * 0.42)
			+ tint * (sheath * sheath_flow * 0.44 * cyl + filaments * 0.68);
	}
	if (k == 5) {
		float arcs = 0.0;
		float halo = 0.0;
		float arc_mask = clamp(wf.a * 0.85 + wf.r * 0.45 + flow * 0.35, 0.0, 1.25);
		for (int j = 0; j < 2; j++) {
			float a = float(j);
			float lane = along * 11.0 - t * 4.7 + a * 3.37;
			float bind = spow(abs(sin(lane)), 0.7) * sin(3.141593 * s);
			float noise = vnoise(vec2(along * 68.0 - t * 10.0, seed * 7.0 + a * 5.0));
			float pos = (1.0 - 2.0 * a) * bind * (4.8 + noise * 5.2);
			float live = smoothstep(0.10, 0.60, noise) * arc_mask;
			arcs += beam_line(y - pos, 0.92) * live;
			halo += beam_line(y - pos, 2.0) * live;
		}
		float body_sh = beam_line(y, 3.0);
		float ion_flow = clamp(flow * 0.65 + wf.g * 0.35, 0.0, 1.0);
		cover = body_sh * ion_flow * 0.66 * cyl;
		// In calm mode keep the body and allow smooth movement, but lower the contrast of the moving arcs.
		return dark_sheath * cover + hot * beam_line(y, 1.30) * clamp(wf.r * 0.95 + flow * 0.45, 0.0, 1.25)
			+ tint * (body_sh * ion_flow * 0.38 + halo * 0.24)
			+ mix(tint, hot, 0.36) * arcs * mix(0.82, 0.42, fx_calm);
	}
	if (k == 7) {
		// The travelling hex rings are separate oriented rings; this is their pale glass shaft.
		float facet = abs(fract(along * 14.0 + abs(y) * 0.12) - 0.5);
		float edge = beam_line(abs(y) - (2.8 + facet * 1.4), 0.90);
		vec3 prism = mix(vec3(0.34, 0.83, 1.0), vec3(0.82, 0.48, 1.0), smoothstep(-3.0, 3.0, y));
		float glass_sh = beam_line(y, 3.0);
		float glass_flow = clamp(flow * 0.50 + wf.a * 0.50, 0.0, 1.0);
		cover = glass_sh * glass_flow * 0.52 * cyl;
		return dark_sheath * cover * 0.7 + hot * beam_line(y, 1.40) * clamp(flow * 0.75 + wf.r * 0.45, 0.0, 1.0)
			+ tint * glass_sh * glass_flow * 0.34 + prism * edge * clamp(flow * 0.35 + wf.a * 0.52, 0.0, 0.75);
	}
	// Needle: spectral separation at the edge, not a screen sample, and a glint that travels down the shaft.
	float shimmer = sin(along * 59.0 - t * 24.0 + seed * 6.283185);
	float edge = 2.2 + shimmer * 0.45;
	float glint = clamp(flow * 0.70 + wf.a * 0.45, 0.0, 1.15);
	vec3 prism = vec3(0.28, 0.82, 1.0) * beam_line(y - edge, 0.92)
		+ vec3(0.76, 0.43, 1.0) * beam_line(y + edge, 0.88);
	float needle_sh = beam_line(y, 2.0);
	cover = needle_sh * glint * 0.44 * cyl;
	return dark_sheath * cover * 0.65 + hot * beam_line(y, 0.95) * clamp(wf.r * 0.85 + glint * 0.55, 0.0, 1.15)
		+ tint * needle_sh * glint * 0.30 + prism * glint * 0.58;
}

void fragment() {
	float s = vInfo.x; int k = int(vInfo.y + 0.5); float seed = vInfo.z;
	float life = max(vAge.y, 0.001); float age = vAge.x;
	float x = abs(vSide);
	// Fixed beam details use 1080-line pixels (issue 1211).
	float fr = max(VIEWPORT_SIZE.y / 1080.0, 0.0001);
	if (layered_beam(k)) {
		float fade = smoothstep(0.0, mix(0.035, 0.13, fx_calm), age) * (1.0 - smoothstep(life * 0.70, life, age));
		float edge_s = clamp(0.20 / max(vInfo2.x, 0.5), 0.001, 0.015);
		float anchor = smoothstep(0.0, edge_s, s) * (1.0 - smoothstep(1.0 - edge_s, 1.0, s));
		float cover;
		float across = vSide * vPixels / max(vInfo2.y, 0.00001);
		float aperture = 1.0 - smoothstep(0.85, 1.0, abs(across));
		// Fit the authored detail inside narrow bores without enlarging wide cores.
		float beam_y = across * max(vInfo2.y / fr, 12.0) * 0.5;
		vec3 layers = beam_layers(k, s, beam_y, age, seed, cover);
		float power = fade * anchor * vCol.a * aperture;
		ALBEDO = clamp(layers * power * fx_gain, 0.0, 512.0);
		ALPHA = clamp(cover * power, 0.0, 0.94);
	} else {
		float beam_pixels = vPixels;
		float px = x * beam_pixels * 0.5;
		float hot_width = k == 6 ? 3.0 * fr : max(3.0, beam_pixels * 0.17);
		float glow_width = k == 6 ? 11.0 * fr : max(7.0, beam_pixels * 0.48);
		float core = exp(-2.772589 * px * px / (hot_width * hot_width));
		float sheath = exp(-2.772589 * px * px / (glow_width * glow_width));
		float fast = texture(kit_flow, vec2(fract(s * 3.0 - age * 2.4 + seed), vSide * 0.5 + 0.5)).g;
		float slow = texture(kit_flow, vec2(fract(s * 2.0 + age * 0.7 + seed), vSide * 0.5 + 0.5)).b;
		float env = smoothstep(0.0, mix(0.025, 0.12, fx_calm), age) * (1.0 - smoothstep(max(life - 0.16, 0.0), life, age));
		float edge_e = clamp(0.25 / max(vInfo2.x, 0.5), 0.001, 0.025);
		float ends = smoothstep(0.0, edge_e, s) * (1.0 - smoothstep(0.95, 1.0, s));
		vec3 hot = mix(vec3(1.0, 0.97, 0.92), vCol.rgb, 0.14);
		vec3 tint = vCol.rgb;
		float motion = 0.75 + 0.5 * fast;
		float fork_hot = 0.0; float fork_glow = 0.0;
		vec3 colour = vec3(0.0);
		bool custom_plume = false;
		if (engine_plume && (k == 0 || k == 3)) {
			// Issue 3904 (RULEBOOK 6.9a): every faction's main drive samples an authored, seamlessly looping Cycles
			// volume burn (tools/blender/vfx/drive_plume_3904): R hot core, G flame body, B cooling outer wash. The three
			// rocket and ion fleets share lw_drive_plume; issue 4154 gave glass, flesh and obsidian a burn each, with the
			// same three fields. The old Sunward path looped lw_trail_exhaust_torp, a
			// one-shot torpedo launch puff (fireball, then grey smoke, then a hard wrap from frame 7 to 0), and drove its
			// smoke density as white core at about 3x: that was the white wall and the white/grey strobe. Every frame
			// of this burn carries the same energy, so phase never changes brightness, and the gains below keep the
			// hottest core under the AgX shoulder at a full cruise burn instead of clipping it.
			custom_plume = true;
			int pstyle = int(plume_style + 0.5);
			float tk = clamp(throttle_k, 0.15, 1.5);
			float burn = clamp(tk / 1.15, 0.0, 1.0);
			// The texture spans the ribbon's true width, but never under 9 pixels inside its padded 12 pixel quad.
			// Once the burn is under about 30 pixels across (camera 170), mip averaging takes the light out of its
			// small hot core; far_lift gives it back so a distant drive reads as a flame, not a thin dim line.
			float vis_px = max(vInfo2.y, 9.0);
			float across = vSide * vPixels / vis_px;
			float far_lift = mix(1.0, 2.2, 1.0 - smoothstep(12.0, 30.0, vInfo2.y));
			float inside = 1.0 - smoothstep(0.82, 1.0, abs(across));
			vec2 puv = clamp(vec2(0.5 + across * 0.5, s), vec2(0.004), vec2(0.996));
			// The loop rate is fixed per faction style. Throttle only sets reach and brightness: a rate that followed it
			// moved the phase by scene_t times the rate change, so late in a battle every throttle step scrubbed many
			// loops at once, a new strobe (Artoo on PR 3913).
			float loop_hz = 1.9 * (pstyle == 1 ? 1.25 : (pstyle == 3 ? 0.8 : 1.0));
			float pf = fract(scene_t * loop_hz + seed * 7.13) * 16.0;
			float p0 = floor(pf);
			float p1 = mod(p0 + 1.0, 16.0);
			vec4 f0 = texture(plume_fields, (vec2(mod(p0, 4.0), floor(p0 / 4.0)) + puv) * 0.25);
			vec4 f1 = texture(plume_fields, (vec2(mod(p1, 4.0), floor(p1 / 4.0)) + puv) * 0.25);
			vec4 fld = mix(f0, f1, pf - p0);
			fld.rgb *= fld.rgb;   // stored as a square root for precision
			float core_f = fld.r * inside;
			float body_f = fld.g * inside;
			float wash_f = fld.b * inside;
			// A longer burn (cruise) reaches further down the authored plume before the tip thins out.
			float reach = mix(0.78, 1.0, burn);
			float tail = 1.0 - smoothstep(reach - 0.22, reach, s);
			float sputter = k == 3 ? mix(cough(scene_t - s * 0.2, seed), 0.8, fx_calm) : 1.0;
			float kc = mix(0.55, 1.0, burn);
			float kb = mix(0.62, 1.0, burn);
			// Issue 4154: one four-stop ramp a faction (fx/thrust_profile.gd) colours the burn from bell to tip. The core
			// keeps its heat longest, the body starts at the second stop (so the root is never a white slab) and the
			// wash has already cooled ahead of both.
			vec3 c_core = drive_ramp(s * 0.5);
			vec3 c_body = drive_ramp(max(s, plume_ramp[1].a));
			vec3 c_wash = drive_ramp(max(s + 0.22, plume_ramp[2].a * 0.75));
			float g_core = 1.10; float g_body = 0.66; float g_wash = 0.34;   // Sunward: a small hot heart in a forge body
			if (pstyle == 1) {
				// Meridian ion spear: a tight core carries it; the turbulent body is only a faint sheath.
				g_core = 1.25; g_body = 0.30; g_wash = 0.18;
			} else if (pstyle == 2) {
				// Hullbreaker rough overburn: a smaller core, a heavier ragged body, a sooty wash.
				g_core = 0.85; g_body = 0.74; g_wash = 0.30;
			} else if (pstyle == 3) {
				// Chorus organic pulse: the whole burn breathes slowly (timing only; the shape stays authored).
				float breath = 0.82 + 0.18 * sin(scene_t * 3.4 + seed * 6.2831853);
				g_core = 1.00 * breath; g_body = 0.70 * breath; g_wash = 0.50;
			} else if (pstyle == 4) {
				// Glasswright pearl silver (Ryan, Dec 13; their lore palette: clear crystal, silver, rainbow edge): the outer
				// wash refracts into a faint rainbow at its edges, which keeps it apart from Meridian's blue spear.
				vec3 prism = clamp(abs(fract(across * 0.35 + s * 0.5 - scene_t * 0.4 + seed + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
				c_wash = mix(c_wash, prism, smoothstep(0.25, 0.85, abs(across)) * 0.36);
				g_core = 1.05; g_body = 0.60; g_wash = 0.42;
			} else if (pstyle == 5) {
				// Eclipse: violet only (R372), wound strands round an empty middle.
				g_core = 1.10; g_body = 0.60; g_wash = 0.55;
			}
			colour = (c_core * core_f * g_core * kc + c_body * body_f * g_body * kb + c_wash * wash_f * g_wash) * tail * sputter * far_lift;
		} else if (k == 0 || k == 3) {
			// One-shot light shafts and tethers keep the original ribbon profile and lifetime envelope.
			float turbulence = fbm(vec2(s * 9.0 - age * 8.0, vSide * 3.0 + seed));
			float shape = spow(1.0 - s, 1.25) * smoothstep(0.22, 0.65, turbulence + 0.2);
			core *= shape * (0.8 + 0.3 * sin(s * 29.0 - age * 9.0));
			sheath *= shape;
			if (k == 3) { motion *= mix(cough(scene_t - s * 0.2, seed), 0.8, fx_calm); }
			ends = 1.0 - smoothstep(0.72, 1.0, s);
		} else if (k == 1) {
			float fade = spow(1.0 - s, 1.5);
			core *= fade * 0.4;
			sheath *= fade * (0.4 + slow);
		} else if (k == 6) {
			// Keep the faction hue in the sheath without whitening it into the
			// trunk. Forks reach outside the trunk's bloom footprint.
			tint /= max(max(tint.r, tint.g), max(tint.b, 0.0001));
			tint = mix(tint, tint * tint * tint * tint, 0.8);
			float strike = floor(age / mix(0.07, 0.23, fx_calm));
			motion = flick(0.75 + 0.25 * h21(vec2(strike, seed)), age, seed);
			// Forks grow from the live jagged path. They occupy distinct filled
			// pixels inside the wider sheath, and never detach from the trunk.
			float q = fract(s * 4.0 + seed);
			float sign_side = mod(floor(s * 4.0 + seed), 2.0) * 2.0 - 1.0;
			float target = sign_side * q * 1.7;
			float d = (vSide - target) * vPixels * 0.5 / fr;
			float window = smoothstep(0.0, 0.04, q) * (1.0 - smoothstep(0.32, 0.55, q));
			fork_hot = exp(-2.772589 * d*d / 4.0) * window;
			fork_glow = exp(-2.772589 * d*d / 25.0) * window;
		} else if (k == 9) {
			float tissue = fbm(vec2(s * 14.0 - age * 3.0, vSide * 2.0 + seed));
			core *= 0.5 + tissue;
			sheath *= smoothstep(0.2, 0.7, tissue + 0.2);
			hot = mix(hot, tint, 0.5);
		}
		if (custom_plume) {
			ALBEDO = clamp(colour * vCol.a * fx_gain, 0.0, 512.0);
		} else {
			colour = hot * (core * 1.35 + fork_hot) + tint * (sheath * (0.55 + slow * 0.7) + fork_glow * 0.5);
			ALBEDO = clamp(colour * vCol.a * motion * env * ends * fx_gain, 0.0, 512.0);
		}
		ALPHA = 0.0;
	}
}
"""


static func null_lance_code() -> String:
	# Issue 3130: RIBBON now uses blend_premul_alpha across all beam kinds (non-beam ribbons keep ALPHA=0.0 additive).
	return RIBBON

# Directional RCS thruster cone-jet shader (issue 2042): replaces round Gaussian billboard dots with a short
# nozzle-anchored directional cone jet (hot core, soft wash, quick fade) for mechanical gas factions, plus
# faction-native non-mechanical modes for Glasswrights (prismatic vane flare), Chorus (organic vent pulse),
# and Eclipse (cold violet null ripple). VERTEX.x in 0..1 along jet axis, VERTEX.y in -0.5..0.5 across width.
# One shared ShaderMaterial per jet_kind; per-puff state rides in instance uniforms.
const RCS_JET := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform float jet_kind = 0.0;
uniform sampler2D rcs_atlas : filter_linear, repeat_disable;
uniform sampler2D rcs_thick : filter_linear, repeat_disable;
instance uniform vec3 jet_dir = vec3(-1.0, 0.0, 0.0);
instance uniform float jet_len = 1.6;
instance uniform float w_root = 0.28;
instance uniform float w_tip = 1.15;
instance uniform float age_u = 0.0;
instance uniform float alpha_k = 1.0;
instance uniform float jet_seed = 0.0;
instance uniform float meridian_jet = 0.0;
instance uniform vec3 core_col = vec3(1.0, 0.96, 0.88);
instance uniform vec3 wash_col = vec3(0.85, 0.9, 1.0);
varying vec2 vUv;
void vertex() {
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 wdir = snorm(jet_dir);
	float u = clamp(age_u, 0.0, 1.0);
	int kind = int(jet_kind + 0.5);
	float s = VERTEX.x;
	// The axial edge starts at the mouth. Eclipse plays its baked ring on a square along the same axis.
	float ext = jet_len;
	float w;
	if (kind == 3) {
		// Measure at the vent so the whole pulse keeps one size as the camera pulls back.
		float depth = max(-(VIEW_MATRIX * vec4(origin, 1.0)).z, 0.01);
		float px1 = max(px_world(1.0, depth, PROJECTION_MATRIX), frame_world(1.0, depth, PROJECTION_MATRIX, VIEWPORT_SIZE.y));
		float rad = max(clamp(w_tip * 1.15, 0.72, 1.80), 8.0 * px1);
		ext = 2.0 * rad;
		w = ext;
	} else {
		if (kind == 0) {
			ext *= (0.72 + 0.34 * smoothstep(0.0, 0.16, u)) * (1.0 - 0.10 * u);
		} else if (kind == 2) {
			ext *= (0.76 + 0.32 * smoothstep(0.0, 0.16, u)) * (1.0 - 0.10 * u);
		}
		float depth = max(-(VIEW_MATRIX * vec4(origin + wdir * (s * ext), 1.0)).z, 0.01);
		float px1 = max(px_world(1.0, depth, PROJECTION_MATRIX), frame_world(1.0, depth, PROJECTION_MATRIX, VIEWPORT_SIZE.y));
		if (kind == 0) {
			w = max(mix(w_root, w_tip * (1.0 + 0.22 * u), spow(s, 0.90)), mix(2.4, 4.8, s) * px1);
		} else {
			w = kind == 1 ? max(w_tip * 1.5, 8.0 * px1) : max(mix(w_root * 0.95, w_tip * 0.90, spow(s, 0.85)), mix(2.6, 5.2, s) * px1);
		}
	}
	vec3 wp = origin + wdir * (s * ext);
	vec3 c = cross(wdir, CAMERA_POSITION_WORLD - wp);
	if (dot(c, c) < 1e-6) {
		vec3 up = abs(wdir.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		c = cross(wdir, up);
	}
	wp += snorm(c) * VERTEX.y * w;
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
	vUv = VERTEX.xy;
}
void fragment() {
	float s = clamp(vUv.x, 0.0, 1.0);
	float u = clamp(age_u, 0.0, 1.0);
	int kind = int(jet_kind + 0.5);
	vec3 col = vec3(0.0);
	if (kind == 0) {
		// Issue 3140 (RULEBOOK 6.9a): single physical bore compressed-gas jet sampled from the RTX 5080 Mantaflow
		// vent flipbook; twin-bore Sunward blocks place two real emitters at the physical twin bore origins.
		vec2 ruv = vec2(0.5 + vUv.y * 0.24, mix(0.81, 0.51, s));
		float last_frame = mix(7.0, 10.0, meridian_jet);
		float rf = min(mix(2.0 * meridian_jet, last_frame, u) + jet_seed * 0.8, last_frame);
		float r0 = floor(rf);
		float r1 = min(r0 + 1.0, last_frame);
		vec2 rv0 = (vec2(mod(r0, 4.0), floor(r0 / 4.0)) + ruv) * 0.25;
		vec2 rv1 = (vec2(mod(r1, 4.0), floor(r1 / 4.0)) + ruv) * 0.25;
		float rb = fract(rf);
		vec4 ra = mix(texture(rcs_atlas, rv0), texture(rcs_atlas, rv1), rb);
		vec4 rt = mix(texture(rcs_thick, rv0), texture(rcs_thick, rv1), rb);
		float root_in = smoothstep(0.0, 0.07, s) * (1.0 - smoothstep(0.78, 1.0, s));
		float kick = smoothstep(0.0, 0.06, u) * (1.0 - smoothstep(0.18, 0.52, u));
		float throat_core = clamp(rt.b * 1.45 + ra.g * 0.45, 0.0, 1.2) * ra.a * (1.0 - smoothstep(0.12, 0.52, s)) * (0.45 + 0.85 * kick);
		float steam = ra.a * (0.55 + 0.65 * rt.g) * root_in;
		float env = 1.0 - smoothstep(0.45, 1.0, u);
		vec3 core_gain = mix(vec3(1.45), vec3(1.65, 1.95, 2.2), meridian_jet);
		col = (core_col * throat_core * core_gain + wash_col * steam * 0.82) * env;
	} else {
		// Issue 4154 (RULEBOOK 6.9a): glass, flesh and obsidian play their own Cycles burst once
		// (tools/blender/vfx/drive_plume_3904/faction_fields.py): R core, G body, B wash, stored as a square root.
		float is_eclipse = step(2.5, jet_kind);
		float is_chorus = (1.0 - is_eclipse) * step(1.5, jet_kind);
		float turn = is_eclipse * jet_seed * 6.2831853;   // no two Eclipse ripples tear in the same place
		vec2 c = vec2(vUv.y, s - 0.5);
		vec2 buv = vec2(cos(turn) * c.x - sin(turn) * c.y, sin(turn) * c.x + cos(turn) * c.y) + 0.5;
		if (max(abs(buv.x - 0.5), abs(buv.y - 0.5)) > 0.498) { discard; }   // a tile's border is black
		float bf = u * 15.0;
		float b0 = floor(bf);
		float b1 = min(b0 + 1.0, 15.0);
		vec3 fld = mix(texture(rcs_atlas, (vec2(mod(b0, 4.0), floor(b0 / 4.0)) + buv) * 0.25).rgb,
			texture(rcs_atlas, (vec2(mod(b1, 4.0), floor(b1 / 4.0)) + buv) * 0.25).rgb, fract(bf));
		fld *= fld;
		vec3 eff_core = mix(core_col, mix(core_col, vec3(0.76, 0.56, 1.0), 0.18), is_eclipse);
		vec3 body_col = mix(eff_core, wash_col, 0.55);
		vec3 rim_col = wash_col;
		if (kind == 1) {
			// The rainbow stays at the edges of the light (Ryan, Dec 13: white or silver glass).
			vec3 prism = clamp(abs(fract(s * 0.75 + vUv.y * 0.55 + u * 0.65 + jet_seed + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
			// Compensate the dim glass field after decoding its square-root channels.
			fld *= 2.8;
			rim_col = mix(vec3(0.35, 0.72, 1.0), prism, 0.35);
		}
		// Issue 4209 (Order 38A): boost dark violet Eclipse ripple field so pulses read against dark obsidian hulls.
		fld *= mix(1.0, 1.25, is_eclipse);
		// Issue 4209 (Order 38A): focus Chorus bio-jet core/body and trim blurry wide wash halo.
		vec3 w_ch = mix(vec3(1.7, 1.15, 0.8), vec3(2.1, 0.85, 0.35), is_chorus);
		col = (eff_core * fld.r * w_ch.x + body_col * fld.g * w_ch.y + rim_col * fld.b * w_ch.z) * (1.0 - smoothstep(0.8, 1.0, u));
	}
	ALBEDO = clamp(col * alpha_k * fx_gain, 0.0, 512.0);
}
"""

# Engine exhaust trails that follow a moving ship: a strip through the nozzle's recent positions (world space).
# VERTEX = centre point; NORMAL = the path's direction there; UV = (s along 0..1, side -0.5..0.5);
# CUSTOM0 = (colour, intensity); CUSTOM1 = (width0, width1, seed, style) with style 0 clean, 1 sooty sputter, 2 spore puffs,
# 3 guttering embers.
const TRAIL := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;
""" + COMMON + """
uniform float trail_elapsed = 0.0;
uniform float trail_style = 0.0;
uniform float anchor_head = 0.0;
uniform vec3 head_world = vec3(0.0);
uniform vec3 head_dir = vec3(-1.0, 0.0, 0.0);
uniform float use_strip_taper = 0.0;
uniform sampler2D plume_fields : filter_linear_mipmap, repeat_disable;
uniform vec3 trail_ember = vec3(0.0);
uniform float core_heat = 0.0;   // issue 4352: only a torpedo's or a rocket's wake sets it
varying vec4 vCol;
varying vec4 vInfo;
varying float vAlong;
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wd = snorm((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float s = clamp(UV.x + trail_elapsed, 0.0, 1.0);
	float w = mix(CUSTOM1.x, CUSTOM1.y, s);
	float along = use_strip_taper > 0.5 ? CUSTOM1.w : s;
	if (use_strip_taper > 0.5 && anchor_head > 0.5 && along < 0.001) {
		wp = head_world;
		wd = snorm(head_dir);
		s = 0.0;
		w = CUSTOM1.x;
	}
	vec3 side = snorm(cross(wd, CAMERA_POSITION_WORLD - wp));
	float seed = CUSTOM1.z;
	float du = frame_world(1.0, max(-(VIEW_MATRIX * vec4(wp, 1.0)).z, 0.01), PROJECTION_MATRIX, VIEWPORT_SIZE.y);
	float trail_floor = du * 10.0 * (VIEWPORT_SIZE.y / 1080.0);
	w = max(w, trail_floor);
	wp += side * UV.y * w;
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	vCol = CUSTOM0;
	vInfo = vec4(s, UV.y * 2.0, seed, trail_style);
	vAlong = along;
}
void fragment() {
	float s = vInfo.x; float x = abs(vInfo.y); float seed = vInfo.z; int st = int(vInfo.w + 0.5);
	float along = clamp(vAlong, 0.0, 1.0);
	float n = fbm(vec2(s * 14.0 - scene_t * 0.6, vInfo.y * 1.2 + seed * 3.0));
	float n2 = fbm(vec2(s * 40.0 - scene_t * 0.5, vInfo.y * 2.0 + seed * 3.0));
	n = 0.5 * n + 0.5 * n2;
	float m = smoothstep(0.25, 0.75, n + 0.15);
	float across = exp(-x * x * 2.2);
	float fade = spow(1.0 - s, 1.8);
	vec3 col = mix(vCol.rgb, vec3(0.30, 0.38, 0.60), smoothstep(0.0, 0.55, s));
	float root = smoothstep(0.0, 0.025, s);
	vec3 hot = vec3(0.0);
	float col_gain = 1.4;
	if (use_strip_taper > 0.5) {
		float taper = mix(1.0, 0.22, spow(max(s, along), 0.8));
		float xt = x / max(taper, 0.14);
		across = exp(-xt * xt * 2.6);
		float core_across = exp(-xt * xt * 15.0);
		float tail_end = 1.0 - smoothstep(0.78, 1.0, along);
		fade = spow(1.0 - s, 1.65) * tail_end;
		float lum = dot(vCol.rgb, vec3(0.2126, 0.7152, 0.0722));
		col = mix(vCol.rgb, vCol.rgb * 0.55 + vec3(lum * 0.25), smoothstep(0.0, 0.65, s));
		root = anchor_head > 0.5 ? smoothstep(0.0, 0.05, along) : smoothstep(0.0, 0.18, along);
		vec3 core_col = st == 3 ? vec3(1.0) : vec3(1.0, 0.97, 0.92);
		hot = mix(vCol.rgb, core_col, 0.55) * core_across * (0.65 * (1.0 - 0.55 * s));
		// Continue the nozzle's authored body into the wake. Keep the faint tail beyond the burn.
		vec2 uv = clamp(vec2(0.5 + vInfo.y * 0.5, along), vec2(0.004), vec2(0.996));
		float frame = fract(scene_t * 1.9 + seed * 7.13) * 16.0;
		float a = floor(frame);
		float b = mod(a + 1.0, 16.0);
		vec3 fields = mix(texture(plume_fields, (vec2(mod(a, 4.0), floor(a / 4.0)) + uv) * 0.25).rgb,
			texture(plume_fields, (vec2(mod(b, 4.0), floor(b / 4.0)) + uv) * 0.25).rgb, fract(frame));
		fields *= fields;
		m *= 0.55 + 0.45 * max(fields.g, fields.b);
		hot *= 0.55 + 0.45 * fields.r;
		col_gain = 1.45;
	}
	if (st == 1) {
		col = mix(col, vec3(0.35, 0.25, 0.18), 0.5) * (0.5 + 0.5 * mix(cough(scene_t - s * 3.0, seed), 0.7, fx_calm));
	} else if (st == 2) {
		m *= 0.6 + 0.8 * smoothstep(0.55, 0.8, fbm(vec2(s * 22.0 - scene_t * 0.4, seed)));
	} else if (st == 3) {
		col *= 0.55 + 0.45 * vnoise(vec2(s * 9.0 - scene_t * 2.0, seed));
		if (use_strip_taper > 0.5) {
			col += trail_ember * spow(vnoise(vec2(s * 60.0 - scene_t, seed * 3.0)), 12.0) * 2.0;
		} else {
			col += vec3(1.0, 0.5, 0.15) * spow(vnoise(vec2(s * 60.0 - scene_t, seed * 3.0)), 12.0) * 2.0;
		}
	}
	if (use_strip_taper <= 0.5) {
		hot = mix(col, vec3(1.0, 0.94, 0.82), 0.6) * exp(-x*x*16.0) * 0.5;
	}
	float live = core_heat * (1.0 - fx_calm);
	if (live > 0.0) {
		// White at the nozzle, the round's own colour through the body, then the old cold tail.
		float peak = max(vCol.r, max(vCol.g, vCol.b));
		float body = smoothstep(0.05, 0.30, s) * (1.0 - smoothstep(0.45, 0.85, s));
		col = mix(col, vCol.rgb * 0.85, body * 0.5 * live);
		hot = mix(hot, vec3(peak) * exp(-x * x * 10.0) * 1.15, (1.0 - smoothstep(0.02, 0.34, s)) * live);
	}
	ALBEDO = clamp((col * across * m * col_gain + hot) * root * fade * vCol.a * fx_gain, 0.0, 512.0);
}
"""

# Ship exhaust keeps TRAIL's nozzle anchor, age, taper, tint and opacity.
# Only the vertex inputs change: a fixed index strip reads world-space history.
static func ship_trail_code(points: int) -> String:
	var c: String = TRAIL.replace("uniform float trail_elapsed = 0.0;",
		"uniform vec4 pts[%d];\nuniform float levels[%d];\nuniform int count = 0;\nuniform float life = 2.6;\nuniform float trail_clock = 0.0;\nuniform vec3 eng;\nuniform vec3 widths;" % [points, points])
	c = c.replace("""	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wd = snorm((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float s = clamp(UV.x + trail_elapsed, 0.0, 1.0);
	float w = mix(CUSTOM1.x, CUSTOM1.y, s);
	float along = use_strip_taper > 0.5 ? CUSTOM1.w : s;""", """	int n = max(count, 2);
	int k = min(int(VERTEX.x + 0.5), n - 1);
	vec3 wp = pts[k].xyz;
	vec3 wd = snorm(pts[min(k + 1, n - 1)].xyz - pts[max(k - 1, 0)].xyz);
	float s = clamp((trail_clock - pts[k].w) / life, 0.0, 1.0);
	float w = mix(widths.x, widths.y, s);
	float along = float(k) / float(n - 1);""")
	c = c.replace("CUSTOM1.x", "widths.x").replace("CUSTOM1.z", "widths.z").replace("vCol = CUSTOM0;", "vCol = vec4(eng, levels[k]);")
	assert(c.contains("vCol = vec4(eng, levels[k]);") and not c.contains("CUSTOM1") and not c.contains("trail_elapsed"))
	return c


# Issue 1558 item 8: a kit torpedo/rocket trail. Same look as TRAIL, but the strip is one shared fixed mesh (point i
# in VERTEX.x, side in UV.y) and its samples come in the `pts` array (xyz world position, w birth time), so a moving
# round only uploads a small uniform each frame instead of building a new ArrayMesh. Samples past `count` collapse
# onto the last one with no width, so the unused end of the strip has no area.
static func kit_trail_code(points: int) -> String:
	var c: String = TRAIL.replace("uniform float trail_elapsed = 0.0;",
		"uniform vec4 pts[%d];\nuniform int count = 0;\nuniform float life = 0.38;\nuniform vec4 eng = vec4(1.0);\nuniform vec3 widths = vec3(0.1, 0.2, 0.0);" % points)
	c = c.replace("""	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wd = snorm((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float s = clamp(UV.x + trail_elapsed, 0.0, 1.0);
	float w = mix(CUSTOM1.x, CUSTOM1.y, s);
	float along = use_strip_taper > 0.5 ? CUSTOM1.w : s;
	if (use_strip_taper > 0.5 && anchor_head > 0.5 && along < 0.001) {
		wp = head_world;
		wd = snorm(head_dir);
		s = 0.0;
		w = CUSTOM1.x;
	}""", """	int n = max(count, 1);
	int i = int(VERTEX.x + 0.5);
	int k = min(i, n - 1);
	vec3 wp = pts[k].xyz;
	vec3 wd = snorm(pts[min(k + 1, n - 1)].xyz - pts[max(k - 1, 0)].xyz);
	float s = clamp((scene_t - pts[k].w) / max(life, 0.001), 0.0, 1.0);
	float w = i < n ? mix(widths.x, widths.y, s) : 0.0;
	float along = s;""")
	c = c.replace("w = max(w, trail_floor);", "w = i < n ? max(w, trail_floor) : 0.0;")
	c = c.replace("float seed = CUSTOM1.z;", "float seed = widths.z;")
	c = c.replace("vCol = CUSTOM0;", "vCol = eng;")
	c = c.replace("varying vec4 vInfo;", "varying vec4 vInfo;\nuniform vec4 contact_plane = vec4(0.0);")
	c = c.replace("VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;",
		"wp -= contact_plane.xyz * max(dot(wp, contact_plane.xyz) - contact_plane.w, 0.0);\n\tVERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;")
	assert(c.contains("uniform vec4 pts[") and c.contains("vCol = eng;") and c.contains("float seed = widths.z;") and c.contains("i < n ? max(w") and not c.contains("CUSTOM1") and c.contains("uniform vec4 contact_plane") and c.contains("wp -= contact_plane.xyz"))
	return c


# Strike-craft history from squadron_wing's real stern samples. Kept here so
# attack runs and live wings use the same kit without changing their movement.
const CRAFT_TRAIL := """shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform sampler2D kit_flow : filter_linear, repeat_enable;
uniform float clock_now = 0.0;
uniform float newest_birth = 0.0;
uniform float oldest_birth = -1.0;
uniform float trail_len = 1.0;
uniform float width_k = 0.026;
uniform float alpha_k = 0.56;
uniform float life = 0.65;
uniform float trail_style = 0.0;
uniform float anchor_ready = 0.0;
uniform vec3 head_world = vec3(0.0);
varying vec2 vFromHead;
varying float vWorldLen;
varying float vSide;
varying float vAge;
varying vec3 vTint;
void vertex() {
	float age = max(clock_now - UV2.x, 0.0);
	vec3 p = VERTEX + NORMAL * age * trail_len * 1.2;
	// The newest pair stays on the actual stern between 30 Hz samples.
	if (abs(UV2.x - newest_birth) < 0.0001) { p = head_world; }
	vec3 back = snorm(NORMAL);
	vec3 side = snorm(cross(back, CAMERA_POSITION_WORLD - p));
	float depth = max(-(VIEW_MATRIX * vec4(p, 1.0)).z, 0.01);
	float width = max(trail_len * width_k * (1.0 + age), max(px_world(10.0, depth, PROJECTION_MATRIX), frame_world(8.0, depth, PROJECTION_MATRIX, VIEWPORT_SIZE.y)));
	vec4 pc = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p, 1.0);
	vec4 hc = PROJECTION_MATRIX * VIEW_MATRIX * vec4(head_world, 1.0);
	// issue 1211 / 4368: 1080-line screen pixels provide a distant readability floor; longitudinal
	// tapering runs in world/age space so close zoom (c26) never hard-cuts at 24 pixels.
	vFromHead = (pc.xy / max(pc.w, 0.0001) - hc.xy / max(hc.w, 0.0001)) * VIEWPORT_SIZE * 0.5 * (1080.0 / max(VIEWPORT_SIZE.y, 1.0));
	vWorldLen = length(p - head_world) / max(trail_len, 0.25);
	vSide = UV.y * 2.0 - 1.0;
	vAge = age;
	vTint = COLOR.rgb;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p + side * vSide * width * 0.5, 1.0);
}
void fragment() {
	float distance_px = length(vFromHead);
	float max_life = max(life, 0.05);
	if (anchor_ready < 0.5 || vAge >= max_life) { discard; }
	float age_u = clamp(vAge / max_life, 0.0, 1.0);
	// Issue 4368 (note_027): feather both at max_life and at the live ribbon's trailing sample so
	// short Chorus trails at slow steps (1/14 s) still reach exact 0.0 with zero hard end.
	float strip_span = oldest_birth >= 0.0 ? min(max_life, max(clock_now - oldest_birth, 0.001)) : max_life;
	float strip_u = clamp(vAge / strip_span, 0.0, 1.0);
	float tail_end = (1.0 - smoothstep(0.72, 1.0, age_u)) * (1.0 - smoothstep(0.72, 1.0, strip_u));
	float age_fade = spow(1.0 - age_u, 1.65) * tail_end;
	float dist_floor = (1.0 - smoothstep(8.0, 24.0, distance_px)) * (1.0 - age_u) * 0.22 * tail_end;
	float fade = clamp(age_fade + dist_floor, 0.0, 1.0);
	float flow_coord = max(vWorldLen * 1.35, distance_px / 22.0);
	float flow = texture(kit_flow, vec2(fract(flow_coord - clock_now * 1.4), vSide * 0.5 + 0.5)).g;
	float side_abs = abs(vSide);
	float lat_feather = 1.0 - smoothstep(0.45, 0.98, side_abs);
	float taper_k = mix(1.0, 1.9, age_u);
	float side2 = vSide * vSide * taper_k;
	float core = exp(-side2 * 16.0) * lat_feather;
	float sheath = exp(-side2 * 2.8) * lat_feather;
	int st = int(trail_style + 0.5);
	float bead_d = min(distance_px * 0.37, vWorldLen * 4.5);
	float bead = st == 1 ? 0.0 : exp(-bead_d * bead_d) * exp(-side2 * 6.5) * lat_feather;
	vec3 sheath_col = vTint;
	if (st == 2) {
		vec3 prism = clamp(abs(fract(vSide * 0.4 + flow_coord * 0.65 - clock_now * 0.5 + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
		sheath_col = mix(vTint, prism, smoothstep(0.2, 0.85, side_abs) * 0.35);
	}
	vec3 hot = mix(vTint, vec3(1.0, 0.96, 0.88), st == 1 ? 0.25 : 0.68);
	float core_k = st == 1 ? 0.55 : 1.45;
	ALBEDO = clamp((hot * (core * core_k + bead * 1.15) + sheath_col * sheath * (0.6 + flow)) * fade * alpha_k * 2.0 * fx_gain, 0.0, 512.0);
}
"""

# Debris chips: tumbling 3D shards lit by the scene lights, hot at first.
# a1 = (vel, life); a2 = (spin axis, spin rate); a3 = (size, period, tint, drag); a4 = (heat, seed, 0, 0)
const SHARD := """
shader_type spatial;
render_mode cull_back, fog_disabled;
""" + COMMON + """
varying float vHeat;
varying float vSeed;
varying float vTint;
vec3 rotA(vec3 v, vec3 k, float an) { float c = cos(an); float s = sin(an); return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c); }
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	float age = pAge(a, a3.y);
	float life = a1.w;
	vHeat = 0.0; vSeed = a4.y; vTint = a3.z;
	if (a < 0.0 || age >= life) {
		VERTEX = vec3(0.0, -50000.0, 0.0);
	} else {
		float t = age / life;
		float size = a3.x;
		if (a3.z >= 3.0) {
			// Hit plates must remain pieces at camera 170 after cooling, rather than disappearing into the stars.
			vec3 centre = a0.xyz + (a3.w > 0.0 ? a1.xyz * (1.0 - exp(-a3.w * age)) / a3.w : a1.xyz * age);
			float depth = -(VIEW_MATRIX * MODEL_MATRIX * vec4(centre, 1.0)).z;
			size = max(size, px_world(8.0, depth, PROJECTION_MATRIX));
		}
		float sc = size * (1.0 - smoothstep(0.85, 1.0, t));
		vec3 k = snorm(a2.xyz);
		float an = age * a2.w + a4.y * 6.2831853;
		float dr = a3.w;
		vec3 disp = dr > 0.0 ? a1.xyz * (1.0 - exp(-dr * age)) / dr : a1.xyz * age;
		VERTEX = a0.xyz + disp + rotA(VERTEX, k, an) * sc;
		NORMAL = rotA(NORMAL, k, an);
		vHeat = a4.x * exp(-age * (a3.z >= 3.0 ? 0.85 : 3.5));
	}
}
void fragment() {
	vec3 alb = vec3(0.032, 0.032, 0.036) * (0.6 + 0.9 * fract(vSeed * 17.3));
	if (vTint > 0.5) { alb = vec3(0.05, 0.06, 0.035) * (0.6 + 0.9 * fract(vSeed * 17.3)); }
	if (vTint >= 3.0) { alb = vec3(0.19, 0.16, 0.13) * (0.65 + 0.55 * fract(vSeed * 17.3)); }
	ALBEDO = alb;
	METALLIC = 0.5;
	ROUGHNESS = 0.45;
	EMISSION = vec3(1.0, 0.33, 0.06) * vHeat * 1.2 * fx_gain;
	if ((vTint > 1.5 && vTint < 2.5) || (vTint > 3.5 && vTint < 4.5)) {
		ALBEDO = vec3(0.3, 0.45, 0.6); METALLIC = 0.1; ROUGHNESS = 0.08;
		EMISSION = mix(vec3(0.2, 0.8, 1.0), vec3(0.9, 0.3, 1.0), abs(dot(NORMAL, VIEW))) * (0.08 + vHeat * 0.3) * fx_gain;
	} else if (vTint >= 4.5) {
		// The Acid Thorn breaks into matte bone and dark horn, not hull plating.
		ALBEDO = (vTint < 5.5 ? vec3(0.48, 0.34, 0.19) : vec3(0.14, 0.08, 0.04)) * (0.75 + 0.35 * vSeed);
		METALLIC = 0.0; ROUGHNESS = 0.82; EMISSION = vec3(0.0);
	}
}
"""

# Hull-hit fragments. The old SHARD material also serves other effects, so it has its own shader.
# a0 = (origin, born); a1 = (velocity, life); a2 = (tumble axis, spin); a3 = (size, phase, profile key, drag).
# a4 = (linear hull paint, fracture heat); the remaining texels carry the hit UV and finish.
# Negative profile keys mark the lead pieces.
const HIT_FRAGMENT := """
shader_type spatial;
render_mode cull_back, fog_disabled;
""" + COMMON + RUPTURE.SECTION + """
uniform sampler2D fragment_meshes : filter_nearest, repeat_disable;
uniform sampler2D fragment_instances : filter_nearest, repeat_disable;
uniform int glass_profile;
uniform vec3 fragment_roles[18];
uniform vec3 fragment_cut[18];
uniform vec4 fragment_light[6];
varying flat int interior_id;
// FINISH_SAMPLERS
varying vec4 part_pos; // template position and distance from cap centre toward the rim
varying flat vec4 surface_data; // surface class, glass, heat, visibility
varying flat vec3 paint;
varying flat vec4 finish_tint; // ship albedo multiplier and roughness
varying flat vec4 finish_orm; // metallic, specular, packed ORM present, source slot
varying flat float normal_scale;
varying vec2 paint_uv;
varying vec2 tear_uv;
vec3 turn_fragment(vec3 v, vec3 k, float c, float s) {
	return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c);
}
vec4 particle_data(int column, int slot_index) {
	return texelFetch(fragment_instances, ivec2(column, slot_index), 0);
}
void vertex() {
	int slot_index = INSTANCE_ID;
	vec4 a0 = particle_data(1, slot_index);
	vec4 a1 = particle_data(2, slot_index);
	float age = scene_t - a0.w;
	if (age < 0.0 || age >= a1.w) {
		VERTEX = vec3(0.0, -50000.0, 0.0);
	} else {
		vec4 a2 = particle_data(3, slot_index);
		vec4 a3 = particle_data(4, slot_index);
		vec4 a4 = particle_data(0, slot_index);
		bool lead = a3.z < 0.0;
		int profile = int(lead ? -1.0 - a3.z : a3.z);
		int row = profile * 3;
		vec4 points = texelFetch(fragment_meshes, ivec2(VERTEX_ID, row), 0);
		vec4 normals = texelFetch(fragment_meshes, ivec2(VERTEX_ID, row + 1), 0);
		tear_uv = texelFetch(fragment_meshes, ivec2(VERTEX_ID, row + 2), 0).xy;
		vec3 centre = a0.xyz + pDisp(a1.xyz, a3.w, 0.0, age);
		float depth = -(VIEW_MATRIX * MODEL_MATRIX * vec4(centre, 1.0)).z;
		float pixel = frame_world(1.0, depth, PROJECTION_MATRIX, 1080.0);
		// Mid-sized pieces get a smaller boost. Flecks still follow their world size.
		float floor_px = lead ? 10.0 : 6.5 * smoothstep(0.21, 0.45, a3.x);
		float scale = max(a3.x, px_world(floor_px, depth, PROJECTION_MATRIX));
		float distance_fade = lead ? 1.0 : smoothstep(0.55, 1.45, scale / pixel);
		float t = age / a1.w;
		vec3 axis = snorm(a2.xyz);
		float angle = a3.y * 6.2831853 + age * a2.w;
		float c = cos(angle);
		float s = sin(angle);
		VERTEX = centre + turn_fragment(points.xyz, axis, c, s) * scale;
		NORMAL = turn_fragment(normals.xyz, axis, c, s);
		part_pos = points;
		paint = a4.rgb * mix(0.65, 1.05, a3.y);
		vec4 patch_u = particle_data(5, slot_index);
		vec4 patch_v = particle_data(6, slot_index);
		// Use the real size in the source patch even when the battle camera lifts the image size.
		vec2 offset = (points.xz + vec2(a3.y - 0.5, fract(a3.y * 7.0) - 0.5) * 0.55) * a3.x;
		paint_uv = patch_u.xy + patch_u.zw * offset.x + patch_v.xy * offset.y;
		finish_tint = particle_data(7, slot_index);
		vec4 finish_row = particle_data(8, slot_index);
		finish_orm = vec4(finish_row.xyz, patch_v.z);
		interior_id = clamp(int(finish_row.w), 0, 5);
		normal_scale = patch_v.w;
		float heat = a4.w * (1.0 - smoothstep(0.08, 1.05, age));
		surface_data = vec4(normals.w, float(profile >= glass_profile), heat, distance_fade * (1.0 - smoothstep(0.55, 1.0, t)));
	}
}

// Build the normal-map basis from the same UV gradients as the material. This also
// follows the smooth cap normals through folds and preserves the wall's hard normals.
vec3 mapped_normal(vec3 n, vec3 dx, vec3 dy, vec2 ux, vec2 uy, vec2 tilt) {
	vec3 t = cross(dy, n) * ux.x + cross(n, dx) * uy.x;
	vec3 b = cross(dy, n) * ux.y + cross(n, dx) * uy.y;
	float scale = max(dot(t, t), dot(b, b));
	return normalize(n + (t * tilt.x + b * tilt.y) * inversesqrt(max(scale, 1e-12)));
}

void fragment() {
	float fade = surface_data.w;
	vec2 dx = dFdx(paint_uv);
	vec2 dy = dFdy(paint_uv);
	vec2 tx = dFdx(tear_uv);
	vec2 ty = dFdy(tear_uv);
	vec3 px = dFdx(VERTEX);
	vec3 py = dFdy(VERTEX);
	float lip_width = min(0.12, fwidth(part_pos.w) * 0.35);
	if (fade < 1.0 && fade <= h21(floor(FRAGCOORD.xy))) {
		discard;
	}
	float wall = step(1.5, surface_data.x);
	float inside = step(0.5, surface_data.x) - wall;
	int slot = int(finish_orm.w);
	float heat = surface_data.z * mix(1.0, 0.45, fx_calm);
	float wear = vnoise(part_pos.xz * vec2(16.0, 29.0) + part_pos.y * 11.0);
	float scorch = smoothstep(0.78, 1.0, part_pos.w) * mix(0.25, 0.69, wear);
	float lip = smoothstep(mix(0.87, 0.96, wear) - lip_width, 1.0, part_pos.w);
	vec3 baked = paint * mix(0.64, 1.15, wear);
	vec3 orm = vec3(1.0);
	vec2 map_normal = vec2(0.0);
	// FINISH_SAMPLES
	if (slot >= 0) {
		baked *= finish_tint.rgb;
	}
	int colour_index = 3 * interior_id;
	mat3 rooms = mat3(fragment_roles[colour_index], fragment_roles[colour_index + 1], fragment_roles[colour_index + 2]);
	mat3 cut = mat3(fragment_cut[colour_index], fragment_cut[colour_index + 1], fragment_cut[colour_index + 2]);
	vec4 light = fragment_light[interior_id];
	float depth_in = wall > 0.5 ? clamp(0.5 - tear_uv.y * 0.5, 0.0, 1.0) : 0.72;
	vec4 section_finish;
	vec3 room = section_colour(part_pos.xyz * 4.0, depth_in, wall > 0.5 ? 3 : 1, rooms, cut,
		0.0, light.w, section_finish);
	ALBEDO = mix(baked * (1.0 - 0.58 * scorch), room, inside);
	METALLIC = mix(0.23, 0.63, wall);
	ROUGHNESS = mix(0.79 - 0.15 * wear, 0.38, wall);
	if (slot >= 0) {
		float packed = finish_orm.z;
		AO = mix(1.0, orm.r, packed * (1.0 - wall));
		METALLIC = mix(clamp(finish_orm.x * mix(1.0, orm.b, packed), 0.0, 1.0), 0.36, max(inside, wall));
		ROUGHNESS = clamp(finish_tint.a * mix(1.0, orm.g, packed) + 0.13 * scorch, 0.18, 0.96);
		SPECULAR = finish_orm.y;
	}
	if (wall > 0.5) {
		// Thin paint and a darker liner frame the bright torn alloy. Filter the
		// cross-section boundaries and directional scratch normals at pixel scale.
		float band_aa = max(0.022, (abs(tx.y) + abs(ty.y)) * 0.55);
		float skin = smoothstep(0.38 - band_aa, 0.38 + band_aa, tear_uv.y);
		float liner = 1.0 - smoothstep(-0.44 - band_aa, -0.44 + band_aa, tear_uv.y);
		vec2 grain = tear_uv * vec2(108.0, 4.0);
		float scratch = vnoise(grain);
		float grain_filter = 1.0 - smoothstep(0.28, 1.15, length(fwidth(grain)));
		vec3 torn_edge = room * mix(0.74, 1.18, mix(0.5, scratch, grain_filter));
		ALBEDO = mix(mix(torn_edge, rooms[0] * section_finish.x, liner), baked * 0.59, skin);
		METALLIC = mix(0.83, 0.27, max(skin, liner));
		ROUGHNESS = mix(0.32 + 0.15 * scratch, 0.72, max(skin, liner));
		vec2 grain_normal = vec2(scratch - vnoise(grain + vec2(0.37, 0.0)), (scratch - 0.5) * 0.18);
		NORMAL = mapped_normal(NORMAL, px, py, tx, ty, grain_normal * (0.85 * grain_filter) + map_normal * 0.13);
	} else {
		float ribs = cos((part_pos.z * 22.0 + part_pos.x * 3.0) * 6.2831853);
		float rib_mask = 1.0 - smoothstep(0.10, 0.42, fwidth(part_pos.z * 22.0 + part_pos.x * 3.0));
		ALBEDO *= 1.0 + ribs * 0.27 * inside * rib_mask;
		ROUGHNESS = mix(ROUGHNESS, 0.62 + 0.16 * wear, inside);
		NORMAL = mapped_normal(NORMAL, px, py, dx, dy, map_normal * normal_scale * mix(1.0, 0.62, inside));
		if (inside > 0.5) {
			NORMAL = mapped_normal(NORMAL, px, py, tx, ty, vec2(0.0, ribs * 0.29 * rib_mask));
		}
	}
	vec3 hot_edge = light.rgb * mix(0.62, 1.0, clamp(heat * 1.7, 0.0, 1.0));
	EMISSION = hot_edge * heat * mix(2.1 * lip, 3.7, wall) * mix(0.52, 1.0, wear) * fx_gain;
	AO = mix(AO, section_finish.x, max(inside, wall));
	if (surface_data.y > 0.5) {
		float rim = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
		float prism = clamp(rim + part_pos.x * 0.55 + part_pos.z * 0.35, 0.0, 1.0);
		vec3 spectral = mix(vec3(0.32, 0.78, 0.90), vec3(0.78, 0.57, 0.92), prism);
		ALBEDO = mix(ALBEDO, mix(spectral, light.rgb * 0.20, max(inside, wall)), 0.32 * rim + 0.28 * wall);
		METALLIC = 0.10;
		ROUGHNESS = mix(clamp(ROUGHNESS * 0.55, 0.10, 0.32), 0.23, wall);
		float glint = smoothstep(0.32, 0.86, rim) * (0.28 + 0.39 * lip);
		EMISSION = EMISSION * 0.47 + spectral * (0.045 + glint) * fx_gain;
	}
}
"""


# Bind the original textures for every live finish, using fixed sampler names.
# Explicit gradients keep mip selection correct when neighbouring pieces use different maps.
static func hit_fragment_code(slots: int) -> String:
	var samplers := ""
	var samples := ""
	for i in slots:
		samplers += "uniform sampler2D hull_color_%d : source_color, filter_linear_mipmap_anisotropic, repeat_enable;\n" % i
		samplers += "uniform sampler2D hull_orm_%d : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;\n" % i
		samplers += "uniform sampler2D hull_normal_%d : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;\n" % i
		samples += """
	if (slot == %d) {
		baked = textureGrad(hull_color_%d, paint_uv, dx, dy).rgb;
		orm = textureGrad(hull_orm_%d, paint_uv, dx, dy).rgb;
		map_normal = textureGrad(hull_normal_%d, paint_uv, dx, dy).xy * 2.0 - 1.0;
	}
""" % [i, i, i, i]
	return HIT_FRAGMENT.replace("// FINISH_SAMPLERS", samplers).replace("// FINISH_SAMPLES", samples)


# Shield bubble (one per shielded ship, an ellipsoid round the hull). Up to 6 hits at once, each with a bright core and
# ripple rings out from the impact; a fresnel rim lights near the hit. style: 0 Voidsworn (gold veil, crackling),
# 1 Hegemony (clean hex lattice), 2 Corsair (patchy, flickering), 3 Ithar (smooth prismatic veil).
# Break (brk_t, brk_dir): that facing flares, then tears away.
static func shield_contact_color(faction: String, rim: Color) -> Color:
	match faction:
		"meridian", "sunward": return Color.WHITE
		"eclipse": return Color(0.91, 0.82, 1.0)
	return rim.lerp(Color.WHITE, 0.85)


const SHIELD := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
""" + COMMON + """
// Issue 3323 (RULEBOOK 6.9a): Blender Cycles baked shield atlases (also backs VS_SHIELD_LOOK=fitted control)
uniform sampler2D shield_surface : filter_linear_mipmap, repeat_enable;
uniform sampler2D shield_ripple : filter_linear, repeat_disable;
uniform sampler2D shield_events : filter_linear, repeat_disable;
uniform vec3 col = vec3(1.0);
uniform vec3 contact_col = vec3(1.0);
uniform vec3 rad = vec3(1.0);
uniform bool fitted_shape = false;
uniform int style = 0;
uniform vec4 hits[6];
uniform vec4 hitw[6];
uniform vec2 ion_arc = vec2(-100.0, 0.0); // start time and azimuth in the shield's frame
uniform float brk_t = -100.0;
uniform vec3 brk_dir = vec3(1.0, 0.0, 0.0);
uniform float regen_t = -100.0;
// issue 1078, R340: the failure look is 2, the clean collapse; 0 the old per-faction break and 1 energy shear stay only
// for dev comparisons; brk_low gives the shear its cheaper crack network
uniform int brk_look = 2;
uniform bool brk_low = false;
// issue 1239: the collapse's close time (COLLAPSE_CLOSE, fx_ship.gd) and how long the break plays in all (1.6 s, longer for a slower close)
uniform float brk_close = 1.225;
uniform float brk_win = 1.6;
// the bubble's rim (faction look data, shield_edge): 0 none, 1 a colour, 2 rainbow (reserved for the coming lore looks)
uniform int edge_mode = 0;
uniform vec3 edge_col = vec3(1.0);
// issue 1446 (R246): the sides shield power is routed to (fx_ship.gd _set_route) pulse quickly at the rim
uniform vec4 route_on = vec4(0.0);
uniform vec3 route_dirs[4];
varying vec3 vL;
varying vec3 vNL;
varying vec3 vW;
varying vec3 vN;
void vertex() {
	// The fitted mesh is in hull units; the egg keeps its original unit-sphere coordinates.
	vL = fitted_shape ? VERTEX / rad : VERTEX;
	vNL = fitted_shape ? NORMAL : snorm(NORMAL / rad);
	vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vN = fitted_shape ? snorm(MODEL_NORMAL_MATRIX * NORMAL) : snorm((MODEL_MATRIX * vec4(NORMAL / rad, 0.0)).xyz);
}
vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 1e-5);
}
vec4 tri_tex(sampler2D tex, vec3 p, vec3 w) {
	return texture(tex, p.yz) * w.x + texture(tex, p.zx + vec2(0.31, 0.17)) * w.y + texture(tex, p.xy + vec2(0.53, 0.29)) * w.z;
}
vec4 dom_tex(sampler2D tex, vec3 p, vec3 w) {
	if (w.x >= w.y && w.x >= w.z) { return texture(tex, p.yz); }
	if (w.y >= w.z) { return texture(tex, p.zx + vec2(0.31, 0.17)); }
	return texture(tex, p.xy + vec2(0.53, 0.29));
}
vec4 flip4(sampler2D atlas, vec2 uv, float u) {
	float f = clamp(u, 0.0, 0.999) * 15.0;
	float f0 = floor(f);
	float f1 = min(f0 + 1.0, 15.0);
	vec2 c0 = vec2(mod(f0, 4.0), floor(f0 * 0.25));
	vec2 c1 = vec2(mod(f1, 4.0), floor(f1 * 0.25));
	vec2 suv = clamp(uv, vec2(0.01), vec2(0.99));
	return mix(texture(atlas, (c0 + suv) * 0.25), texture(atlas, (c1 + suv) * 0.25), fract(f));
}
void fragment() {
	vec3 lp = vL * rad;
	vec3 nl = snorm(vNL);
	vec3 w3 = tri_w(nl);
	float I = 0.0;
	float contact = 0.0;
	float maxR = length(rad);
	float web = 0.0;
	float strain = 0.0;
	float wpx = px_world(1.0, -VERTEX.z, PROJECTION_MATRIX);
	float far = smoothstep(0.08, 0.45, wpx);
	for (int i = 0; i < 6; i++) {
		vec4 h = hits[i];
		float age = scene_t - h.w;
		float life = max(hitw[i].y, 1e-3);
		if (age < 0.0 || age > life) { continue; }
		float f = age / life;
		float fade = (1.0 - f) * (1.0 - f) * smoothstep(0.0, 0.025, age);
		float d = length(lp - h.xyz);
		float S = hitw[i].x;
		float s_cap = min(S, 1.8);
		float max_local = max(maxR * 0.72, wpx * 18.0);
		float spread = clamp(hitw[i].z, wpx * 14.0, max_local);
		float mask = 1.0 - smoothstep(spread * 0.28, spread * 0.92, d);
		vec3 hn = snorm(h.xyz / rad);
		vec3 t1 = snorm(cross(abs(hn.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), hn));
		vec3 t2 = cross(hn, t1);
		vec3 rel = lp - h.xyz;
		vec2 tang = vec2(dot(rel, t1), dot(rel, t2));
		float tlen = length(tang);
		vec2 rdir = tlen > 1e-4 ? tang / tlen : vec2(1.0, 0.0);
		vec2 ruv = rdir * (d / max(spread * 1.05, wpx * 14.0)) * 0.5 + 0.5;
		vec4 rp = flip4(shield_ripple, ruv, f);
		float rg = pow(rp.r, 1.35) * 1.45 * (0.85 + 0.35 * rp.a);
		vec2 cuv = rdir * (d / max(1.5 + s_cap * 0.45, wpx * 7.0)) * 0.5 + 0.5;
		float cflare = (cuv.x > 0.0 && cuv.x < 1.0 && cuv.y > 0.0 && cuv.y < 1.0) ? flip4(shield_ripple, cuv, clamp(age / 0.22, 0.0, 1.0)).b : 0.0;
		float core = cflare * 2.0 * (1.0 - f) * mix(1.0, 0.25, fx_calm);
		float ga = clamp(age / min(life, 0.55), 0.0, 1.0);
		float hemi = smoothstep(-0.35, 0.65, dot(snorm(vL), snorm(h.xyz / rad)));
		float glow_all = (1.0 - ga) * (1.0 - ga) * smoothstep(0.0, 0.04, age) * (0.025 + 0.045 * far) * (0.35 + 0.65 * hemi) * mix(1.0, 0.5, fx_calm);
		float ripple_fade = pow(max(1.0 - f, 0.0), 1.3) * smoothstep(0.0, 0.025, age);
		contact += core * fade * s_cap * (1.0 - smoothstep(0.07, 0.18, age));
		I += rg * mask * (0.65 + 0.35 * s_cap) * ripple_fade * s_cap + glow_all * min(S, 1.3);
		if (hitw[i].w > 0.5) {
			float beat = 0.3 + 0.7 * pow(0.5 + 0.5 * cos(age * 16.0), 2.0);   // 2.5 a second, under WCAG 2.3.1's three (issue 4283)
			float side = smoothstep(0.45, 0.8, dot(snorm(vL), snorm(h.xyz / rad)));
			strain = max(strain, side * mask * fade * mix(beat, 0.55, fx_calm));
		}
		web += mask * (1.0 - f) * (1.0 - f) * S;
	}
	// regen shimmer: wide softly feathered Blender energy veil sweeping stern to bow
	float ra = scene_t - regen_t;
	if (ra > 0.0 && ra < 1.0) {
		float rx = ((vL.x * 0.5 + 0.5) - ra * 1.25 + 0.12) * 1.25 + 0.5;
		if (rx > 0.0 && rx < 1.0) {
			float ry = fract((lp.z + lp.y) * 0.05 + ra * 0.25);
			float edge_feath = sin(rx * 3.14159265);
			float r_env = smoothstep(0.0, 0.14, ra) * (1.0 - smoothstep(0.68, 1.0, ra));
			I += flip4(shield_events, vec2(rx, ry), ra).b * edge_feath * r_env * 0.48;
		}
	}
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	float fres = spow(1.0 - abs(dot(normalize(vN), V)), 4.0);
	I += strain * (0.25 + 2.0 * fres);
	if (dot(route_on, route_on) > 0.0) {
		vec3 un = normalize(vL);
		float side = 0.0;
		for (int q = 0; q < 4; q++) {
			side = max(side, route_on[q] * smoothstep(0.45, 0.85, dot(un, route_dirs[q])));
		}
		float beat = 0.6 + 0.4 * sin(scene_t * mix(5.5, 2.0, fx_calm));
		I += side * (0.25 + 1.6 * fres) * beat;
	}
	float s_freq = style == 1 ? 0.165 : (style == 3 ? 0.095 : 0.072);
	vec3 s_pos = lp * s_freq;
	vec4 surf = tri_tex(shield_surface, s_pos + vec3(scene_t * (style == 2 ? 0.025 : 0.012)), w3);
	vec4 frac_s = tri_tex(shield_surface, s_pos, w3);
	vec4 dom = dom_tex(shield_surface, s_pos, w3);
	float pat = 1.0;
	if (style == 0) {
		pat = 0.48 + 1.15 * surf.r + 0.30 * surf.a;
	} else if (style == 1) {
		pat = 0.30 + 1.85 * mix(frac_s.g, dom.g, 0.78) + 0.30 * dom.a;
	} else if (style == 2) {
		float fl = mix(step(0.3, fract(dom.b * 7.3 + floor(scene_t * 6.0) * 0.37)), 0.8, fx_calm);
		pat = mix(0.5, 1.0, fl) * (0.38 + 1.10 * surf.r + 0.30 * surf.a);
	} else {
		pat = 0.55 + 0.70 * surf.r + 0.35 * dom.a;
	}
	vec3 C = col;
	if (style == 3) {
		float hue = fract(dot(vN, vec3(0.3, 0.5, 0.2)) + scene_t * 0.1);
		C = mix(col, clamp(abs(fract(hue + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0) * length(col) * 0.6, 0.3);
	}
	if (edge_mode == 1) {
		C = mix(C, edge_col * length(col) * 0.577, smoothstep(0.1, 0.6, fres));
	} else if (edge_mode == 2) {
		float eh = fract(dot(vN, vec3(0.5, 0.3, 0.7)) * 1.5 + fres * 0.8);
		C = mix(C, clamp(abs(fract(eh + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0) * length(col) * 0.7, smoothstep(0.15, 0.7, fres));
	}
	float total = I * pat * (0.9 + 1.2 * fres);
	float ba = scene_t - brk_t;
	bool breaking = ba > 0.0 && ba < brk_win;
	vec2 net = vec2(1.0 - frac_s.g, dom.b);
	float hot = 0.0;
	if (brk_look == 1 && (breaking || web > 0.002)) {
		float wl = frac_s.g * min(web, 1.5);
		total += wl * 1.4 * (0.7 + 0.3 * pat);
		hot += wl * 0.4;
	}
	if (breaking && brk_look != 0) {
		vec3 un = normalize(vL);
		float facing = dot(un, normalize(brk_dir));
		float dist = (1.0 - facing) * 0.5;
		float life = 1.0 - ba / brk_win;
		float calm = mix(1.0, 0.3, fx_calm);
		float add = exp(-ba * 7.0) * exp(-dist * dist * 40.0) * 1.4 * calm * (0.5 + 0.5 * pat);
		float alive = 1.0;
		float pid = dom.b;
		float stut = style == 2 ? mix(mix(0.45, 1.0, step(0.45, fract(pid * 11.7 + floor(scene_t * 4.5) * 0.43))), 0.8, fx_calm) : 1.0;
		if (brk_look == 1) {
			float ct = ba - (dist * 0.55 + net.y * 0.05);
			float line = frac_s.g;
			float lead = line * exp(-ct * ct * 160.0) * 3.0 * calm;
			float glow = line * step(0.0, ct) * exp(-ct * 2.6) * 1.7;
			float pt = ct - net.y * 0.12;
			alive = pt < 0.0 ? 1.0 : exp(-pt * 8.0);
			float flare = smoothstep(-0.05, 0.0, pt) * exp(-max(pt, 0.0) * 9.0) * 0.9 * calm;
			add += ((lead + glow) * (0.65 + 0.35 * pat) + flare * pat) * stut;
			hot += lead * 0.5;
		} else {
			float gw = style == 3 ? 1.0 : 0.0;
			float flash = exp(-ba * 12.0) * 0.3 * calm;
			float bp = 1.0 - clamp((ba - 0.08) / max(brk_close - 0.08, 0.05), 0.0, 1.0);
			float wave_n = surf.r - 0.5;
			float wave_amp = mix(0.045, 0.028, gw) * smoothstep(0.0, 0.14, bp) * (1.0 - smoothstep(0.85, 1.0, bp));
			float bp_w = clamp(bp + wave_n * wave_amp, 0.0, 1.0);
			float bw = 0.026 + 0.022 * bp + 0.018 * gw;
			float bd = (dist - bp_w) / bw;
			float band_env = smoothstep(0.06, 0.18, ba) * step(0.001, bp) * mix(1.0, 0.6, fx_calm);
			float wx = bd * 0.25 + 0.5;
			float wy = fract(dot(lp, vec3(0.05, 0.07, 0.06)) + ba * 0.35);
			float wtex = (wx > 0.0 && wx < 1.0) ? flip4(shield_events, vec2(wx, wy), clamp(ba / max(brk_close, 0.1), 0.0, 1.0)).b : 0.0;
			float band = wtex * 2.2 * (1.0 + gw * (1.0 - fx_calm)) * band_env;
			float lead_d = (dist - (bp_w - bw * 2.1)) / (bw * 0.85);
			float edge_wave = exp(-lead_d * lead_d) * (0.55 + 0.65 * surf.r) * (1.0 + 0.5 * gw * (1.0 - fx_calm)) * band_env * smoothstep(0.02, 0.12, bp);
			float rim_tear = exp(-bd * bd * 4.5) * (0.55 + 1.05 * frac_s.g) * (1.0 + 0.4 * gw * (1.0 - fx_calm)) * band_env;
			alive = 1.0 - smoothstep(bp_w - bw * 0.85, bp_w + bw * 0.85, dist);
			float kt = ba - brk_close;
			float knot = kt > 0.0 ? exp(-dist * dist * mix(600.0, 300.0, gw)) * exp(-kt * 5.0) * 3.0 * (1.0 + gw * (1.0 - fx_calm)) * calm * (0.6 + 0.4 * pat) : 0.0;
			add += (flash * pat * 0.5 + (band + rim_tear) * (0.55 + 0.45 * pat) + edge_wave * (0.4 + 0.6 * pat)) * stut + knot;
			hot += (band * 0.25 + rim_tear * 0.35 + edge_wave * 0.15 + knot * 0.5) * (1.0 - gw);
		}
		add += alive * 0.28 * pat * (0.3 + 0.7 * fres);
		total = total * alive + add * life * (0.55 + 0.45 * fres);
		contact *= alive;
	} else if (breaking) {
		vec3 un = normalize(vL);
		float facing = dot(un, normalize(brk_dir));
		float dist = (1.0 - facing) * 0.5;
		float life = 1.0 - ba / brk_win;
		float calm = mix(1.0, 0.3, fx_calm);
		float add = exp(-ba * 7.0) * exp(-dist * dist * 40.0) * 1.6 * calm * (0.5 + 0.5 * pat);
		float alive = 1.0;
		if (style == 0) {
			float ct = ba - (dist * 0.7 + dom.b * 0.2);
			float crack = frac_s.g * smoothstep(-0.25, 0.0, ct) * exp(-max(ct, 0.0) * 2.5) * 2.4;
			float sheet = ct < 0.0 ? 0.0 : exp(-ct * 5.0) * 0.9 * calm;
			alive = ct < 0.0 ? 1.0 : exp(-ct * 6.0);
			add += crack * (0.6 + 0.4 * pat) + sheet * pat * 0.6;
		} else if (style == 1) {
			float ct = ba - (dist * 0.9 + dom.b * 0.25);
			float rim = frac_s.g * smoothstep(-0.3, 0.0, ct) * step(ct, 0.0) * 1.6;
			float pop = smoothstep(-0.06, 0.0, ct) * step(ct, 0.0) * 1.8 * calm;
			alive = step(ct, 0.0);
			add += (rim + pop) * alive;
		} else if (style == 2) {
			float tdie = dist * 0.7 + dom.b * 0.45;
			float ct = ba - tdie;
			float stut = mix(0.35, 1.0, step(0.45, fract(dom.b * 11.7 + floor(scene_t * 4.5) * 0.43)));
			float on = mix(stut, 0.5 + 0.5 * cos(min(ba, tdie) * 3.0), fx_calm);
			alive = ct < 0.0 ? on * smoothstep(0.0, -0.35, ct) + 0.15 : 0.0;
			float seam = frac_s.g * step(ct, 0.0) * 0.6;
			add += alive * (0.5 + 0.5 * pat) * 0.45 + seam + smoothstep(-0.05, 0.0, ct) * step(ct, 0.0) * 0.8 * calm;
		} else {
			float zone = smoothstep(-0.1, 0.5, facing);
			float tear = smoothstep(ba * 1.3 - 0.1, ba * 1.3, 1.0 - facing + (surf.r - 0.5) * 0.4);
			float edge = exp(-spow((1.0 - facing - ba * 1.3) / 0.08, 2.0)) * 2.5 * life * (0.5 + 0.5 * frac_s.g);
			add += zone * (exp(-ba * 6.0) * 1.4 * calm * pat + edge) * tear;
			alive = tear;
		}
		if (style != 2) { add += alive * 0.3 * pat * (0.3 + 0.7 * fres); }
		total = total * alive + add * life * (0.55 + 0.45 * fres);
		contact *= alive;
	}
	float ion = 0.0;
	float ion_core = 0.0;
	float ia = scene_t - ion_arc.x;
	if (!breaking && ia >= 0.0 && ia < 0.45) {
		vec3 un = snorm(vL);
		vec3 iax = snorm(vec3(cos(ion_arc.y), 0.42, sin(ion_arc.y)));
		vec3 anchor = iax * rad;
		vec3 t0 = snorm(cross(vec3(0.0, 1.0, 0.0), iax));
		vec3 u0 = cross(iax, t0);
		float tilt = (fract(ion_arc.x * 1.73 + ion_arc.y * 0.61) - 0.5) * 0.48;
		float ct = cos(tilt);
		float st = sin(tilt);
		vec3 t_side = t0 * ct + u0 * st;
		vec3 t_up = -t0 * st + u0 * ct;
		vec3 irel = lp - anchor;
		float idist = length(irel);
		float far_i = smoothstep(0.08, 0.32, wpx);
		float iscale = max(clamp(min(rad.x * 0.34, max(rad.y, rad.z) * 0.95), 1.8, 4.4), wpx * 13.0);
		float front = smoothstep(0.28, 0.65, dot(un, iax)) * smoothstep(0.15, 0.48, dot(nl, iax));
		vec2 tang = vec2(dot(irel, t_side), dot(irel, t_up));
		float tlen = length(tang);
		float rmask = 1.0 - smoothstep(iscale * 0.78, iscale * 1.02, tlen);
		if (front > 0.001 && rmask > 0.001) {
			float wrap = clamp(idist / max(tlen, 1e-4), 1.0, 1.28);
			vec2 iuv = (tang * wrap) / iscale * 0.5 + 0.5;
			if (iuv.x > 0.0 && iuv.x < 1.0 && iuv.y > 0.0 && iuv.y < 1.0) {
				float iu = clamp(ia / 0.45, 0.0, 0.999);
				float fi = floor(mix(iu, 0.25, fx_calm) * 16.0);
				vec2 icell = vec2(mod(fi, 4.0), floor(fi * 0.25));
				vec2 suv = clamp(iuv, vec2(0.01), vec2(0.99));
				vec4 iarc = texture(shield_events, (icell + suv) * 0.25);
				if (far_i > 0.05) {
					float e = min(wpx / max(2.0 * iscale, 1e-3) * 0.45, 0.018);
					vec2 d1 = clamp(iuv + vec2(e, 0.0), vec2(0.01), vec2(0.99));
					vec2 d2 = clamp(iuv - vec2(e, 0.0), vec2(0.01), vec2(0.99));
					vec2 d3 = clamp(iuv + vec2(0.0, e), vec2(0.01), vec2(0.99));
					vec2 d4 = clamp(iuv - vec2(0.0, e), vec2(0.01), vec2(0.99));
					vec4 s1 = texture(shield_events, (icell + d1) * 0.25);
					vec4 s2 = texture(shield_events, (icell + d2) * 0.25);
					vec4 s3 = texture(shield_events, (icell + d3) * 0.25);
					vec4 s4 = texture(shield_events, (icell + d4) * 0.25);
					float r_hi = max(iarc.r, max(max(s1.r, s2.r), max(s3.r, s4.r)));
					float g_avg = (iarc.g + s1.g + s2.g + s3.g + s4.g) * 0.2;
					iarc.r = mix(iarc.r, r_hi * 0.72, far_i);
					iarc.g = mix(iarc.g, max(iarc.g, g_avg * 1.15), far_i);
				}
				float i_env = front * rmask * smoothstep(0.0, 0.04, ia) * (1.0 - smoothstep(0.32, 0.45, ia));
				ion_core = iarc.r * mix(1.35, 1.95, far_i) * i_env;
				ion = iarc.g * mix(0.42, 0.85, far_i) * i_env;
			}
		}
	}
	if (total + contact + ion + ion_core < 0.002) { discard; }
	C = mix(C, vec3(length(col)) * 0.62, clamp(hot, 0.0, 0.75));
	ALBEDO = clamp((C * total + contact_col * contact + vec3(0.76, 0.92, 1.0) * ion_core + vec3(0.30, 0.62, 1.0) * ion) * fx_gain, 0.0, 512.0);
}
"""

# Inside hull damage (fx_breach.gd): cavity floors, the backs of the skin and peeled plates, frames and decks, conduits,
# cables and spines, the cut edge. One mesh per ship; each vertex carries its mark: CUSTOM0 (centre, R), CUSTOM1 (outward
# normal, opened at), CUSTOM2 (cavity depth, heat, seed, style). COLOR.r is the part (0 floor, 0.25 skin back, 0.5 frame
# or deck, 0.75 conduit, 0.85 bone, 1 cut edge), COLOR.g a shade. Lit by the scene (the hull shadows it) plus a fire
# point inside that the scene's lights cannot give; deeper is darker. Fires settle to a smoulder; a lance cut glows
# white, then red, then goes black; acid keeps a faint green working glow.
# HOLE and MARK share BreachStyle in fx.gd.
# Issue 2966 r6 (Ryan Dec 4 2026: one model, never paint standing in for shape): torn plate, breach lips, rim frames and
# hull back faces wear the hull's own finish: the faction's plate tone (faction_looks.json wound.plate, the exterior
# plating's mean linear albedo) under the same micro grain and grain relief as the exterior detail layer (render/look.gd
# _detail_layer), at the same grain size in game units. A faction without wound.plate keeps plate_on false (old look).
# Issue 2966 r7 (Neon look r6, FIX FIRST 1): the r6 bump took screen derivatives of the grain's own height (dFdx(h)) at
# full strength against a tiny view-space det, so every 2x2 pixel quad got a random normal: black and white static.
# Now the relief is the hull's own detail normal map (render/look.gd detail_maps()[1], the map the exterior detail layer
# uses), sampled triplanar with mipmaps (mip-safe: far away it flattens instead of aliasing), whiteout blended in model
# space, then carried to view space through the surface's own geometric Jacobian (dFdx of the position, which is smooth;
# never of a texture). The grain runs at the exterior's size in game units: the p to game scale k is read from the same
# Jacobian, so no fitted scale has to be passed in. The albedo is the plate tone under the grain normalised to its mean:
# the same dark forged iron as the exterior, with no edge brightening.
# Issue 2966 r7: see INTERIOR's fragment and fx_hull.gd's wreck damage code: a back face's depth scale (a string so it
# splices into shader source). 0.99985 moves it 0.015 percent of its distance farther, about 3 mm at camera 26.
const BACK_FACE_DEPTH := "0.99985"

const PLATE_FINISH := """
uniform bool plate_on = false;
uniform vec3 plate_tone = vec3(0.05);
uniform sampler2D plate_grain : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plate_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool plate_has_normal = false;
uniform float plate_tiles = 0.9;
uniform float plate_relief = 0.6;
uniform float plate_grain_mean = 0.85;
vec3 plate_tn(vec2 uv) {
	vec2 t = (texture(plate_normal, uv).rg * 2.0 - 1.0) * plate_relief;
	return vec3(t, sqrt(max(1.0 - dot(t, t), 0.0)));
}
// Issue 2966 r8 (Neon look r7, FIX FIRST 2): one grain octave at the exterior's size left a torn petal (a few tenths
// of a game unit) inside one smooth patch of grain, and metal 0.55 at roughness 0.5 lit every flat facet as one pale
// sheen under the 6.9 key. A second, finer octave (hammer and scale marks) rides on the first in colour and relief, and
// the grain also sets the roughness: forged iron is rough and dull, with only its worn high spots a little smoother.
vec2 plate_t2(vec2 uv, vec2 uv2) {
	return ((texture(plate_normal, uv).rg * 2.0 - 1.0) + (texture(plate_normal, uv2).rg * 2.0 - 1.0) * 0.8) * plate_relief;
}
vec3 plate_tn2(vec2 uv, vec2 uv2) {
	vec2 t = plate_t2(uv, uv2);
	t *= min(1.0, 0.92 / max(length(t), 1e-4));
	return vec3(t, sqrt(max(1.0 - dot(t, t), 0.0)));
}
vec3 plate_forged(vec3 p, vec3 n_model, vec3 view_pos, inout vec3 view_n, inout float rough) {
	vec3 dpx = dFdx(view_pos);
	vec3 dpy = dFdy(view_pos);
	vec3 dmx = dFdx(p);
	vec3 dmy = dFdy(p);
	float lm = length(dmx) + length(dmy);
	float k = lm > 1e-9 ? (length(dpx) + length(dpy)) / lm : 1.0;
	vec3 q = p * plate_tiles * k;
	vec3 q2 = q * 3.7 + vec3(0.37, 0.11, 0.73);
	vec3 nm = normalize(n_model);
	vec3 w = pow(abs(nm), vec3(4.0));
	w /= max(dot(w, vec3(1.0)), 1e-4);
	vec4 g = texture(plate_grain, q.xy) * w.z + texture(plate_grain, q.xz) * w.y + texture(plate_grain, q.zy) * w.x;
	vec4 g2 = texture(plate_grain, q2.xy) * w.z + texture(plate_grain, q2.xz) * w.y + texture(plate_grain, q2.zy) * w.x;
	vec3 grain = mix(vec3(1.0), g.rgb, g.a) / max(plate_grain_mean, 0.2);
	vec3 grain2 = mix(vec3(1.0), g2.rgb, g2.a) / max(plate_grain_mean, 0.2);
	grain *= mix(vec3(1.0), grain2, 0.7);
	float gl = dot(grain, vec3(0.3333));
	rough = clamp(0.86 - 0.16 * smoothstep(0.85, 1.25, gl), 0.6, 0.9);
	if (plate_has_normal && plate_relief > 0.0) {
		vec3 tx = plate_tn2(q.zy, q2.zy);
		vec3 ty = plate_tn2(q.xz, q2.xz);
		vec3 tz = plate_tn2(q.xy, q2.xy);
		tx = vec3(tx.xy + nm.zy, abs(tx.z) * nm.x);
		ty = vec3(ty.xy + nm.xz, abs(ty.z) * nm.y);
		tz = vec3(tz.xy + nm.xy, abs(tz.z) * nm.z);
		vec3 bent = normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);
		vec3 dn = bent - nm * dot(bent, nm);
		// dn = a * dmx + b * dmy in the surface plane; the same a, b on dpx, dpy give it in view space
		float e = dot(dmx, dmx);
		float f = dot(dmx, dmy);
		float gg = dot(dmy, dmy);
		float det2 = e * gg - f * f;
		if (det2 > 1e-24 * max(e * gg, 1e-30)) {
			float r1 = dot(dn, dmx);
			float r2 = dot(dn, dmy);
			float a = (r1 * gg - r2 * f) / det2;
			float b = (r2 * e - r1 * f) / det2;
			vec3 dv = (a * dpx + b * dpy) / max(k, 1e-6);
			// a back face (cull_disabled) or a mirrored hull flips the normal; the bend flips with it
			float s = sign(dot(cross(dmx, dmy), nm)) * sign(dot(cross(dpx, dpy), view_n));
			vec3 bn = view_n + dv * (s == 0.0 ? 1.0 : s);
			view_n = dot(bn, bn) > 1e-8 ? normalize(bn) : view_n;
		}
	}
	return plate_tone * grain;
}
vec3 plate_finish(vec3 p, vec3 n_model, vec3 view_pos, inout vec3 view_n) {
	float rough = 0.8;
	return plate_forged(p, n_model, view_pos, view_n, rough);
}
"""


const HOLE := """
shader_type spatial;
render_mode cull_disabled, fog_disabled;
""" + COMMON + PLATE_FINISH + RUPTURE.TISSUE + RUPTURE.SECTION + RUPTURE.SECTION_UNIFORMS + """
uniform int wound_kind = 0;
uniform float fx_power = 1.0;   // issue 4540: 0 puts every glow out on a burnt-out hulk's own copy
uniform vec3 glow = vec3(1.0, 0.45, 0.12);
uniform int wound_v2 = -1;   // R416 Wounds V2 faction kind (0 Sunward .. 5 Eclipse); -1 off (the old look)
uniform vec3 v2_scorch_col = vec3(0.1);
uniform vec3 v2_rim_metal = vec3(0.6);
uniform vec3 v2_interior_lift = vec3(0.3);
uniform vec3 v2_interior_accent = vec3(1.0, 0.5, 0.15);
uniform vec3 v2_bone;
uniform vec3 v2_organ;
uniform vec3 v2_rupture_ichor;
uniform vec3 v2_rupture_chitin = vec3(0.0);
uniform vec3 v2_rupture_tissue = vec3(0.0);
uniform vec3 v2_rupture_tissue_edge = vec3(0.0);
uniform float v2_rough = 0.6;
uniform float v2_soot = 1.0;
uniform float v2_wreck_soot = 0.3;
uniform float v2_wall_max = 0.11;
varying vec3 vL;
varying vec3 vNl;
varying vec4 vC;
varying vec4 vA;
varying vec4 vB;
varying vec4 vD;
void vertex() {
	if (wound_kind == 1 && int(CUSTOM2.w + 0.5) == 14) {
		float knit = smoothstep(0.0, 3.0, max(scene_t - CUSTOM1.w, 0.0));
		VERTEX += CUSTOM1.xyz * CUSTOM0.w * 0.18 * (1.0 - knit) * (1.0 - COLOR.r);
	}
	vL = VERTEX; vNl = NORMAL; vC = COLOR; vA = CUSTOM0; vB = CUSTOM1; vD = CUSTOM2;
}
void fragment() {
	vec3 centre = vA.xyz;
	float R = max(vA.w, 1e-3);
	vec3 axis = vB.xyz;
	float t0 = vB.w;
	float heat = vD.y;
	float seed = vD.z;
	int style = int(vD.w + 0.5);
	vec3 fire = centre - axis * vD.x * 0.55;
	float part = vC.r;
	bool chitin = wound_v2 == 3 && v2_rupture_chitin.r > 0.0 &&
		(part > 0.95 || (part > 0.8 && part < 0.9 && vC.b <= 0.4));
	float age = max(scene_t - t0, 0.0);
	float hot = heat * mix(0.45, 1.0, exp(-age / 10.0));
	float fl = flick(0.7 + 0.3 * vnoise(vec2(scene_t * 7.0, seed)) * vnoise(vec2(scene_t * 17.0, seed + 3.0)) * 2.0, scene_t, seed);
	vec3 p = vL / R;
	float n1 = fbm(p.xy * 3.1 + p.zx * 2.3 + seed);
	float n2 = fbm(p.yz * 9.0 + p.xy * 5.0 + seed * 2.0);
	float deep = clamp(dot(centre - vL, axis) / R, 0.0, 1.5);
	float ao = mix(1.0, 0.25, smoothstep(0.0, 0.9, deep));
	// r3 verdict: the frames and decks inside were lost in black; a little more albedo lets the fire light pick them out
	vec3 base = vec3(0.012, 0.009, 0.007) * (0.6 + 0.8 * vC.g) * (0.7 + 0.6 * n1);
	float rough = 0.72;
	float metal = 0.25;
	if (part > 0.2 && part < 0.3) { base *= 1.8; metal = 0.6; rough = 0.5; }
	if (part > 0.95) { base = vec3(0.06, 0.057, 0.054) * (0.8 + 0.4 * n2); rough = 0.55; metal = 0.5; ao = 0.8; }
	else if (part > 0.8) { base = vec3(0.025, 0.019, 0.013) * (0.75 + 0.35 * n2); rough = 0.45; metal = 0.0; ao = 1.0; }
	else if (part > 0.6) { base = mix(vec3(0.014, 0.01, 0.007), vec3(0.008, 0.008, 0.009), vC.g) * (0.8 + 0.4 * n2); rough = 0.5; }
	else if (part > 0.4) { base *= 1.2; }
	vec3 toF = fire - vL;
	float dist = length(toF) / R;
	if (part < 0.8) { base *= mix(0.5, 1.0, smoothstep(0.2, 1.4, dist)); }
	vec3 Nl = snorm(vNl) * (FRONT_FACING ? 1.0 : -1.0);
	float lam = 0.25 + 0.75 * max(dot(Nl, toF / max(length(toF), 1e-4)), 0.0);
	float fall = 1.0 / (1.0 + dist * dist * 5.0);
	float emb = 0.0;
	if (wound_v2 <= 2 && hot > 0.0 && dist < 1.4) {
		emb = smoothstep(0.66, 0.88, fbm(p.xy * 6.0 + p.zx * 4.0 + vec2(seed, scene_t * 0.12))) * (part < 0.3 ? 1.0 : 0.3);
	}
	vec3 gc = glow;
	if (style == 8) { gc = vec3(0.42, 0.46, 0.08); hot *= 0.2; }
	if (style == 4) { hot *= 0.3; }
	vec3 em = gc * (lam * fall * 0.6 * fl * (0.3 + 0.7 * smoothstep(0.1, 0.8, deep)) + emb * 0.8 * (0.6 + 0.4 * fl) * (1.0 - smoothstep(0.3, 1.4, dist))) * hot;
	if (style == 1) {
		// a lance cut: the metal round the burn-through is molten, white, then orange, then dull red, then black
		float cool = exp(-age / 3.0);
		float m = cool * (part > 0.95 ? 1.0 : 0.6) * (1.0 - smoothstep(0.3, 2.5, dist));
		em = heatRamp(m) * m * 4.0;
		base *= 1.0 - 0.5 * cool;
	} else if (style == 5 || style == 6 || style == 0) {
		if (part > 0.95) { em += gc * exp(-age / 0.7) * 0.35 * heat * (0.7 + 0.3 * fl); }
	}
	// R416 (Nov 24, Ryan's yes): the old Chorus magenta flesh, Glasswright glow and Eclipse bus looks are retired; the V2
	// look below is the only faction look
	vec3 em_hdr = vec3(0.0);   // Fable B-review H2: rim heat, bus tips and fresh burns (the HDR band; R555, no soft cap)
	float glass_spec = 0.0;   // issue 4048: the Glasswright mouth's own sheen (0: the shared value below)
	if (wound_v2 >= 0) {
		// R416 5.2: the inside of an open wound in the faction's own matter, lit (never a black portal): the cut edge shows
		// the plate's bare thickness, the mouth dressing its own material (COLOR.b: 0.25 beam or cable, 0.5 tendon,
		// 0.75 crystal shard, 1 power bus), a soft accent glow from deep inside, no fire on glass, flesh or obsidian
		float dress = vC.b;
		bool metalk = wound_v2 <= 2;
		base = v2_interior_lift * (0.35 + 0.5 * n1) * (part < 0.3 ? 0.6 : 1.0) * (0.75 + 0.5 * vC.g);
		rough = v2_rough;
		metal = metalk ? 0.55 : (wound_v2 == 5 ? 0.6 : 0.0);
		if (part > 0.95) { base = v2_rim_metal * (0.75 + 0.35 * n2); rough = metalk ? 0.38 : (wound_v2 == 5 ? 0.44 : 0.2); metal = metalk ? 0.85 : (wound_v2 == 5 ? 0.5 : 0.1); ao = 1.0; }
		if (wound_v2 != 3 && dress > 0.2 && dress < 0.3) { base = v2_rim_metal * (0.35 + 0.3 * vC.g); metal = wound_v2 == 5 ? 0.5 : 0.75; rough = 0.45; ao = 0.9; }
		if (part > 0.8 && part < 0.9) {
			// R420: wet crimson-umber tendon; dry weathered ochre-ivory bone (0.14 to 0.18 linear, no glow)
			base = dress > 0.4 ? v2_organ * (0.8 + 0.4 * n2) : v2_bone * (0.85 + 0.2 * n2);
			rough = dress > 0.4 ? 0.42 : 0.5; metal = 0.0; ao = 1.0;
		}
		if (dress > 0.7 && dress < 0.8) { base = min(v2_rim_metal * 0.2, vec3(0.18)); rough = 0.05; metal = 0.25; ao = 1.0; }
		if (wound_v2 == 3) {
			metal = 0.0;
			rough = max(rough, 0.42);
		}
		float v2hot = metalk ? hot : 0.0;
		em = v2_interior_accent * (lam * fall * 0.45 * (0.6 + 0.4 * fl) * (0.3 + 0.7 * smoothstep(0.1, 0.8, deep)));
		em_hdr += gc * emb * 0.5 * (0.6 + 0.4 * fl) * (1.0 - smoothstep(0.3, 1.4, dist)) * v2hot;
		if (wound_v2 == 5) {
			// Bare obsidian on the chip and frames. Only the actual plate edge catches violet.
			base *= 0.42;
			rough = 0.66;
			ao = 0.65;
			em = part > 0.95 ? v2_interior_accent * 0.16 : em * 0.08;
		}
		if (dress > 0.9) {
			float bus_pulse = flick(0.7 + n2 * 0.3, scene_t, seed);
			if (wound_v2 == 5) { em += v2_interior_accent * (0.12 + 0.08 * bus_pulse); }
			else { em_hdr += v2_interior_accent * (0.9 + 0.3 * bus_pulse); }
			base *= 0.5;
		}
		if (dress > 0.7 && dress < 0.8) { em += v2_interior_accent * 0.22 * (0.6 + 0.4 * vC.g); }
		if (wound_v2 == 3) { em += v2_interior_accent * 0.05 * pow(abs(sin(p.x * 22.0 + n1 * 5.0)), 8.0) * (0.8 + 0.2 * sin(scene_t * 2.3 + seed)); }
		if (wound_v2 == 4) {
			// Issue 2125 / R431: the facets are geometry, not dark tiles painted over the floor. Colour lives on seams.
			// Issue 4048 (Ryan, Dec 16 2026: "very cheap and not coherent with the rest of the glasswright ship"): the
			// mouth is the hull's own blown glass, vitreous and glossy (0.06 to 0.22), never 0.65 grey plastic. Pane cross
			// sections and snapped canes are ivory pearl, cane roots sit in silver/gilt came collars,
			// crystal splinters are clear glass whose broken facets catch a soft prism at grazing view, and the seams
			// and cane cores are jewel filaments (emerald, sapphire, amethyst, gold) like the stained-glass lattice.
			// Issue 4048 R3 (Ryan, Order 18B: "the wound reads much brighter than the rest of the ship, so it looks odd";
			// I15_11 wound centre 129 against hull 40 to 53, I8_37 cracks clipping to 254): the pearl sits in the hull's
			// own dim ivory rib range, the cavity recedes into shadow, and scene light (glossy rough, glass_spec) carries
			// the sheen. Self-emission is only a faint Fresnel prism and quiet jewel threads, never a self-lit white glare.
			bool rim = part > 0.95;
			bool came = dress > 0.42 && dress < 0.48; // fx_breach GLASS_CAME (distinct from 0.25 thin-chip backing)
			bool seam = dress > 0.60 && dress < 0.65; // fx_breach GLASS_SEAM
			bool shard = dress > 0.7 && dress < 0.8;
			bool cane = dress > 0.35 && dress < 0.4;  // fx_breach GLASS_CANE
			// R555: the interior wall guide (0.11 linear mean; Glasswrights 0.45) and the 0.25 soft-glow guide are sheet warnings judged by eye, never a clamp; a brighter pick shows as picked.
			vec3 pearl = vec3(0.30, 0.33, 0.32);
			float gfres = pow(1.0 - clamp(abs(dot(snorm(NORMAL), VIEW)), 0.0, 1.0), 3.0);
			vec3 gprism = 0.5 + 0.5 * cos(6.2831853 * (vec3(0.0, 0.33, 0.67) + vC.g * 1.7 + gfres * 1.2 + seed * 0.13));
			int jw = int(floor(fract(vC.g * 3.7 + seed * 0.31) * 4.0));
			vec3 jewel = jw == 0 ? vec3(0.25, 1.0, 0.55) : (jw == 1 ? vec3(0.32, 0.58, 1.0) : (jw == 2 ? vec3(0.66, 0.42, 1.0) : vec3(1.0, 0.72, 0.24)));
			base = mix(v2_interior_lift * 0.42, pearl * 0.55, 0.55) * mix(0.38, 0.85, vC.g);
			rough = mix(0.22, 0.14, vC.g);
			metal = 0.0;
			ao = mix(0.28, 0.72, vC.g);
			em = base * 0.02 + mix(v2_interior_accent, gprism, 0.6) * gfres * 0.02;
			glass_spec = 0.5;
			if (rim) {
				base = pearl * mix(0.65, 0.92, vC.g) * (0.92 + 0.16 * n2);
				rough = 0.10;
				ao = 0.85;
				em = gprism * gfres * 0.025;
				glass_spec = 0.55;
			}
			if (came) {
				// Silver/gilt came collar framing a snapped cane root.
				base = vec3(0.34, 0.35, 0.33) * (0.85 + 0.22 * n2);
				rough = 0.18;
				metal = 0.80;
				ao = 0.90;
				em = gprism * gfres * 0.025;
				glass_spec = 0.60;
			}
			if (cane) {
				base = pearl * mix(0.65, 0.95, vC.g);
				rough = 0.12;
				ao = 0.85;
				em = v2_interior_accent * 0.015 + gprism * gfres * 0.025;
				glass_spec = 0.55;
			}
			if (shard) {
				// clear cut glass: little body colour, a strong sheen and the prism catch on its facets
				base = mix(pearl * 0.55, jewel * 0.14, 0.22) * mix(0.8, 1.1, vC.g);
				rough = 0.06;
				ao = 1.0;
				em = mix(v2_interior_accent, gprism, 0.7) * (0.01 + 0.07 * gfres) + jewel * 0.015;
				glass_spec = 0.7;
			}
			if (seam) {
				base = pearl * 0.45;
				rough = 0.08;
				ao = 1.0;
				em = mix(v2_interior_accent, jewel, 0.75) * 0.14 * (0.85 + 0.15 * fl);
				glass_spec = 0.5;
			}
			em_hdr = vec3(0.0);
		}
		// Issue 2966 r6 (one model): with the faction's plate finish on, the cut thickness, the plate's back, the cavity and
		// the frames are the hull's own iron under its grain, never the painted section layer below.
		bool plate_part = plate_on && metalk && style != 14;
		if (plate_part) {
			vec3 plate_n = NORMAL;
			float plate_r = 0.8;
			vec3 plate = plate_forged(vL, vNl, VERTEX, plate_n, plate_r);
			NORMAL = plate_n;
			// Issue 2966 r7: the lip is the same iron as the plate (no 2.2x edge lift: it read chalky silver at cam 26)
			// Issue 2966 r8: forged iron is dull (the grain's roughness, metal 0.35 to 0.45), and the torn lip is
			// scorched darker than the plate behind it, never paler.
			// Issue 2966 r10 (Neon look r9: the breach rows were pixel-identical to r8; r9 only changed the split's
			// rims): the breach lip, plate back and struts take the split rim's dark forged iron too: metal 0.6 (0.4
			// lit flat facets pale under the 6.9 key), scorched darker toward the torn lip, never paler than the plate.
			float lip_n = clamp(0.55 + 0.3 * (n2 - 0.5), 0.0, 1.0);
			if (wound_v2 == 0) {
				if (part > 0.95) {
					// Sunward 3-strip forged bevel: dark charred inner/outer tear seams framing a worked iron middle.
					float bev = clamp(vC.g, 0.0, 1.0);
					base = plate * mix(0.28, 0.78, bev) * mix(1.0, 0.58, lip_n) * vec3(1.04, 0.96, 0.88);
					rough = min(1.0, plate_r * mix(1.16, 0.96, bev));
					metal = mix(0.28, 0.72, bev);
					ao = mix(0.52, 0.88, bev);
				} else if (part > 0.2 && part < 0.3) {
					// Curled plate back: deeply scorched charcoal at the sheared tip, darker forged iron toward the hinge.
					float tip_scorch = 1.0 - clamp(vC.g, 0.0, 1.0);
					base = plate * mix(0.54, 0.20, tip_scorch) * (0.80 + 0.26 * n1);
					rough = mix(max(plate_r * 0.86, 0.56), 0.90, tip_scorch);
					metal = mix(0.72, 0.22, tip_scorch);
					ao = mix(0.62, 0.86, 0.5 * tip_scorch + 0.5 * n2);
				} else if (dress > 0.2 && dress < 0.3) {
					base = plate * mix(0.42, 0.66, vC.g);
					rough = max(plate_r, 0.72);
					metal = 0.65;
					ao = 0.72;
				} else if (part < 0.2) {
					base = plate * mix(0.28, 0.70, vC.g);
					rough = max(plate_r, 0.82);
					metal = 0.35;
				}
			} else {
				if (part > 0.95) { base = plate * mix(1.0, 0.45, lip_n) * 0.85; rough = min(1.0, plate_r * 1.08); metal = 0.6; ao = 0.8; }
				else if (part > 0.2 && part < 0.3) { base = plate * 0.7; rough = plate_r; metal = 0.6; }
				else if (dress > 0.2 && dress < 0.3) { base = plate * 0.75; rough = min(1.0, plate_r * 1.05); metal = 0.6; ao = 0.8; }
				else if (part < 0.2) { base = plate * mix(0.35, 0.8, vC.g); rough = max(plate_r, 0.8); metal = 0.35; }
			}
			// Issue 2966 r10 (Neon: a harsh aliased silver streak on the pinched bevel, a white hotspot on the lip): a
			// thin bevel's normal turns faster than a pixel, so its highlight sparkles. Widen the roughness by the
			// normal's change across the pixel (geometric specular antialiasing) so it reads as a dull worked edge.
			// Issue 2966 r11 (Neon look r10: two pure white blooms in the cavity): forged iron never goes under 0.55 rough,
			// so a curved lip or strut cannot focus the 6.9 key into a 255 highlight.
			// Neon look r13b still found a small glint on a torn lip, so keep the lip at the same matte floor as the split.
			rough = max(rough, part > 0.95 ? 0.78 : 0.55);
		}
		if (wound_v2 != 3 && style != 14 && !plate_part) {
			vec4 finish;
			int layer_role = part > 0.95 ? 3 : (dress > 0.2 ? 2 : (part > 0.3 ? 1 : 0));
			float depth = clamp(deep, 0.0, 1.0);
			vec3 layers = section_colour(p * 0.5, depth, layer_role, interior_roles, interior_cut,
				interior_light_depth, interior_wall_max, finish);
			if (wound_v2 == 4) {
				layers *= section_prism(p * 0.5, depth, finish.y, interior_prism);
				// Issue 4048: keep cleaved glass shards, canes, silver cames, rims and luminous seams pure and vitreous;
				// blend cavity depth onto recessed inner walls only. R3 (Order 18B): the walls take most of the
				// section depth shadow again, so the cavity recedes into the hull's own darkness instead of glowing.
				bool gw_wall = (dress < 0.20 || (dress > 0.22 && dress < 0.28)) && part <= 0.95;
				if (gw_wall) {
					base = mix(base, layers, 0.62);
					ao *= mix(0.65, 1.0, finish.x);
				}
			} else {
				base = mix(base, layers, layer_role == 3 ? 0.55 : 0.78);
				ao *= mix(0.68, 1.0, finish.x);
				rough = mix(rough, interior_roughness, finish.y * 0.28);
				em += section_light(interior_light, finish.z, 0.12 * step(0.2, dress));
			}
		}
		if (style == 1 && wound_v2 != 4) {
			// a fresh lance burn-through: the ember ramp only on Sunward and Hullbreaker steel; Directorate burns
			// blue-white, the other factions glow in their own accent (audit, PR 1755: no orange on them)
			float cool = exp(-age / 3.0);
			float m = cool * (1.0 - smoothstep(0.3, 2.5, dist));
			vec3 hc = (wound_v2 == 0 || wound_v2 == 2) ? heatRamp(cool) : (wound_v2 == 1 ? mix(vec3(0.35, 0.6, 1.0), vec3(0.9, 0.95, 1.0), cool) : v2_interior_accent);
			em_hdr += hc * m * (metalk ? 2.0 : 0.6);
		}
	} else {
	if (part > 0.95) { em += glow * 0.025; base *= 0.6 + n2 * 0.4; }
	if (part > 0.4 && part < 0.9) { em += glow * 0.07; }
	}
	if (style == 14 && wound_v2 != 4) {
		base = wound_kind == 1 ? vec3(0.22, 0.19, 0.10) : (wound_kind == 2 ? vec3(0.48, 0.53, 0.62) : vec3(0.13, 0.15, 0.17));
		em = glow * 0.015;
		em_hdr = vec3(0.0);
	}
	if (chitin) {
		base = v2_rupture_chitin * mix(0.44, 1.0, n2);
		rough = 0.49;
		metal = 0.0;
		em = vec3(0.0);
		em_hdr = vec3(0.0);
	} else if (wound_v2 == 3 && v2_rupture_tissue.r > 0.0 && style != 14) {
		float grain = clamp(0.63 * n1 + 0.37 * n2, 0.0, 1.0);
		base = tissue_albedo(v2_rupture_tissue, v2_rupture_tissue_edge, 1.0 - smoothstep(0.05, 0.9, deep), grain);
		rough = mix(0.59, 0.25, smoothstep(0.32, 0.8, grain));
		metal = 0.0;
		em = vec3(0.0);
		em_hdr = vec3(0.0);
	}
	// Issue 2966 r10/r11 (Neon look r10: an aliased white triangle on the pinched bevel beside the breach, outside the
	// plate finish): a thin bevel's normal turns faster than a pixel, so its highlight sparkles. Every part of the wound
	// widens its roughness by the normal's change across the pixel (geometric specular antialiasing), not only the plate.
	vec3 dn = fwidth(NORMAL);
	float aa_cap = wound_v2 == 4 ? 0.06 : 0.25;
	rough = sqrt(clamp(rough * rough + min(2.0 * dot(dn, dn), aa_cap), 0.0, 1.0));
	ALBEDO = base;
	ROUGHNESS = rough;
	METALLIC = metal;
	AO = ao;
	AO_LIGHT_AFFECT = 1.0;
	SPECULAR = (chitin ? 0.18 : 0.3) * ao;
	if (glass_spec > 0.0) { SPECULAR = glass_spec * ao; }
	// R555: the interior wall guide (0.11 linear mean; Glasswrights 0.45) and the 0.25 soft-glow guide are sheet warnings judged by eye, never a clamp; a brighter pick shows as picked.
	// Rim heat, bus tips and fresh burns (em_hdr) and the soft cavity glow (em) both pass as authored.
	EMISSION = (max(em, vec3(0.0)) + max(em_hdr, vec3(0.0))) * 0.5 * fx_gain * clamp(fx_power, 0.0, 1.0);
}
"""

# Each mark's surface (fx_breach.gd): a thin skin over the hull round the mark, blended on top. Per style: char and
# soot fans, molten metal along a lance cut cooling white to red to black with temper colours past it, glowing slag
# pockets that set dark and glassy, spall rings and radial cracks round a gauss exit, flak pockmarks and scratches,
# acid etching that bubbles and glows faintly, branching electrical burns that crackle and die (ion), scraped bare
# metal (ram). Same vertex data as HOLE plus CUSTOM3 (slot direction, half length).
const PLASMA_DAMAGE := Color(0.35, 0.65, 1.0)
const ION_DAMAGE := Color(0.45, 0.65, 1.0)
const PRISM_DAMAGE := Color(0.8, 0.9, 1.0)
const MARK_STATUS_TINTS := """
const vec3 plasma_damage = vec3(%.3f, %.3f, %.3f);
const vec3 ion_damage = vec3(%.3f, %.3f, %.3f);
const vec3 prism_damage = vec3(%.3f, %.3f, %.3f);
""" % [
	PLASMA_DAMAGE.r, PLASMA_DAMAGE.g, PLASMA_DAMAGE.b,
	ION_DAMAGE.r, ION_DAMAGE.g, ION_DAMAGE.b,
	PRISM_DAMAGE.r, PRISM_DAMAGE.g, PRISM_DAMAGE.b,
]


const MARK := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
""" + COMMON + """
float segd(vec2 p, vec2 a, vec2 b) { vec2 pa = p - a; vec2 ba = b - a; float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0); return length(pa - ba * h); }
// An electrical burn (Lichtenberg figure): trunks forking out from the strike point, two levels of branches, jagged.
// q in units of the mark's radius. Returns (distance to the nearest branch scaled by its width, level of that branch).
vec2 ionTree(vec2 q, float seed) {
	float best = 1e9;
	float lev = 0.0;
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		float a0 = fi * 1.0472 + (h21(vec2(fi, seed)) - 0.5) * 0.8;
		vec2 p0 = vec2(0.0);
		float an = a0;
		for (int j = 0; j < 4; j++) {
			float fj = float(j);
			float len = 0.24 * (1.0 - fj * 0.12);
			an += (h21(vec2(fi * 7.0 + fj, seed + 3.0)) - 0.5) * 0.9;
			vec2 p1 = p0 + vec2(cos(an), sin(an)) * len;
			float w0 = 0.035 * (1.0 - fj * 0.18);
			float d = segd(q, p0, p1) / w0;
			if (d < best) { best = d; lev = 0.0; }
			// a fork off each joint, and a twig off each fork
			float sgn = h21(vec2(fi + fj * 3.0, seed + 9.0)) > 0.5 ? 1.0 : -1.0;
			float ab = an + sgn * (0.6 + 0.5 * h21(vec2(fj, fi + seed)));
			vec2 b1 = p1 + vec2(cos(ab), sin(ab)) * len * 0.75;
			d = segd(q, p1, b1) / (w0 * 0.6);
			if (d < best) { best = d; lev = 1.0; }
			float at = ab - sgn * 0.7;
			vec2 b2 = b1 + vec2(cos(at), sin(at)) * len * 0.45;
			d = segd(q, b1, b2) / (w0 * 0.35);
			if (d < best) { best = d; lev = 2.0; }
			p0 = p1;
		}
	}
	return vec2(best, lev);
}
uniform int wound_kind = 0;
uniform float fx_power = 1.0;   // the same as in HOLE
uniform vec3 glow = vec3(1.0, 0.45, 0.12);
uniform vec3 weapon = vec3(1.0, 0.6, 0.3);
uniform vec3 acid_tint = vec3(0.09, 0.08, 0.06);
""" + MARK_STATUS_TINTS + """
uniform int wound_v2 = -1;   // R416 Wounds V2 faction kind (0 Sunward .. 5 Eclipse); -1 off (the old look)
uniform vec3 v2_scorch_col = vec3(0.1);
uniform vec3 v2_rim_metal = vec3(0.6);
uniform vec3 v2_interior_lift = vec3(0.3);
uniform vec3 v2_interior_accent = vec3(1.0, 0.5, 0.15);
uniform float v2_rough = 0.6;
uniform float v2_soot = 1.0;
uniform float v2_wreck_soot = 0.3;
uniform vec3 eclipse_core;
uniform vec3 eclipse_sheath;
// Straight-edged cells (Voronoi): x the distance to the nearest cell edge in cells, y the cell's own random value.
vec2 v2cells(vec2 p) {
	vec2 g = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0, d2 = 8.0;
	float id = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 o = vec2(float(i), float(j));
			vec2 c = o + vec2(h21(g + o), h21(g + o + 17.3)) - f;
			float d = dot(c, c);
			if (d < d1) { d2 = d1; d1 = d; id = h21(g + o + 5.1); } else if (d < d2) { d2 = d; }
		}
	}
	return vec2(sqrt(d2) - sqrt(d1), id);
}
// Straight radial cracks from the strike point: n of them, each a straight line (no sine waves).
float v2rays(vec2 q, float n, float seed, float w) {
	float best = 1.0;
	for (int i = 0; i < 9; i++) {
		if (float(i) >= n) { break; }
		float an = (float(i) + h21(vec2(float(i), seed)) * 0.7) * 6.2831853 / n;
		vec2 dir = vec2(cos(an), sin(an));
		float along = dot(q, dir);
		float len = 0.7 + 0.9 * h21(vec2(seed, float(i) + 3.0));
		float side = abs(dot(q, vec2(-dir.y, dir.x)));
		float on = step(0.0, along) * (1.0 - smoothstep(len * 0.8, len, along));
		best = min(best, mix(1.0, side / w, on));
	}
	return 1.0 - smoothstep(0.4, 1.0, best);
}
// One joint and a finer side branch per ray. The split starts on its parent
// and inherits its direction, so the web stays joined at every zoom.
float glass_star(vec2 q, float seed, float px) {
	float gap = 2.0;
	for (int i = 0; i < 7; i++) {
		float id = float(i);
		float a = (id + h21(vec2(id, seed)) * 0.72) * 0.897598;
		vec2 ray = vec2(cos(a), sin(a));
		vec2 side = vec2(-ray.y, ray.x);
		float split = h21(vec2(seed, id + 9.0));
		vec2 joint = ray * (0.28 + 0.65 * split);
		float reach = 0.97 + 0.69 * h21(vec2(id + 4.0, seed));
		float lean = h21(vec2(id, seed + 2.7)) - 0.5;
		vec2 tip = ray * reach + side * lean * 0.54;
		vec2 fork = joint + ray * (0.19 + 0.29 * split) - side * sign(lean) * (0.13 + 0.36 * abs(lean));
		gap = min(gap, segd(q, vec2(0.0), joint));
		gap = min(gap, segd(q, joint, tip) * 1.35);
		gap = min(gap, segd(q, joint, fork) * 2.1);
	}
	float width = max(0.022, px);
	return (1.0 - smoothstep(0.0, width, gap)) * (0.022 / width);
}
varying vec3 vL;
varying vec4 vA;
varying vec4 vB;
varying vec4 vD;
varying vec4 vE;
varying float vH;
void vertex() {
	vL = VERTEX; vA = CUSTOM0; vB = CUSTOM1; vD = CUSTOM2; vE = CUSTOM3; vH = CUSTOM2.x;
	// Issue 3221: pull copied full-detail wound overlays toward the camera in view space before projection
	// so they stay ahead of coarser automatic hull LODs in both Forward+ Reverse-Z and Compatibility.
	vec3 vp = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = length(vp);
	float bias = clamp(dist * 0.0022, 0.004, 0.55);
	if (PROJECTION_MATRIX[3][3] > 0.5) {
		vp.z += bias;
	} else if (dist > 1e-4) {
		vp += (-vp / dist) * min(bias, dist * 0.20);
	}
	POSITION = PROJECTION_MATRIX * vec4(vp, 1.0);
}
void fragment() {
	vec3 centre = vA.xyz;
	float R = max(vA.w, 1e-3);
	vec3 axis = snorm(vB.xyz);
	float age = max(scene_t - vB.w, 0.0);
	float seed = vD.z;
	int style = int(vD.w + 0.5);
	vec3 t1 = snorm(cross(axis, abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 t2 = cross(axis, t1);
	vec3 d = vL - centre;
	vec2 q = vec2(dot(d, t1), dot(d, t2));
	float r = length(q);
	float u = r / R;
	float ang = atan(q.y, q.x);
	float n1 = fbm(q / R * 1.7 + seed);
	float a = 0.0;
	vec3 alb = vec3(0.02);
	vec3 em = vec3(0.0);
	float rough = 0.85;
	float hd = u;
	float material_edge = -1.0;
	bool null_fallback = style == 18 && wound_v2 < 0;
	if (wound_v2 == 4 && style != 16 && style != 17 && style != 18) {
		// Issue 4048 (Ryan, Dec 16 2026: the damage "doesnt even look like it's related to the ship"): a hit on blown
		// glass stars into connected forked fractures, broken ring arcs and cleaved micro-facets with tilted facet
		// normals, catching a vitreous sheen and subtle prism glint. No soot halo, no metal trench, no opaque grey disc.
		float px = min(length(fwidth(q / R)) * 0.50, 0.12);
		float star = glass_star(q / R, seed, px);
		vec2 vc = v2cells(q / R * 3.0 + seed);
		float width = max(0.056, 3.0 * px);
		float plane = (1.0 - smoothstep(0.0, width, vc.x)) * (0.056 / width);
		plane *= 1.0 - smoothstep(0.32, 1.21, u);
		// A long cut also carries a clean fracture thread along its axis.
		if (vE.w > 0.0) {
			vec2 line = vec2(dot(vE.xyz, t1), dot(vE.xyz, t2)) * vE.w;
			float gap = segd(q, -line, line) / R;
			star = max(star, 1.0 - smoothstep(0.0, max(px, 0.036), gap));
		}
		float ga = atan(q.y, q.x) * 1.1140846 + seed * 3.0;
		float gcell = floor(ga);
		float rr = 0.2 + 0.25 * h21(vec2(gcell, seed + 2.0));
		float arc = (1.0 - smoothstep(0.012, max(0.03, px * 1.5), abs(u - rr))) * step(0.45, h21(vec2(gcell, seed + 7.0)));
		float chip = step(0.82, vc.y) * (1.0 - smoothstep(0.15, 0.45, u));
		float lines = max(max(star, plane * 0.72), arc * 0.85);
		material_edge = max(star, plane * 0.68);
		vec3 tilt = t1 * (vc.y - 0.5) + t2 * (fract(vc.y * 5.3) - 0.5);
		vec3 view_tilt = mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * tilt);
		NORMAL = normalize(NORMAL + view_tilt * (0.38 / max(length(view_tilt), 0.01)));
		float grazing = pow(clamp(1.0 - abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
		vec3 prism = 0.62 + 0.38 * cos(vec3(0.0, 2.094, 4.189) + vc.y * 6.283 + grazing);
		float glint = chip * smoothstep(0.82, 1.0, fract(vc.y * 7.0 + dot(VIEW, vec3(1.3, 2.1, 0.7)) * 1.5));
		// Issue 4048 R3 (Ryan, Order 18B: the wound "reads much brighter than the rest of the ship"; overlapping I8_37
		// cracks clipped to 254): a cool frosted fracture in the hull's own value range, never snow white. A lighter
		// decal lets the stained glass read through the web, and the crack only catches scene light and a faint prism.
		vec3 pearl = vec3(0.28, 0.31, 0.31);
		alb = mix(mix(pearl, vec3(0.45, 0.48, 0.49), lines), prism, 0.14 + 0.28 * grazing);
		float cover = max(lines, chip * 0.3);
		a = cover * (style == 14 ? 0.30 : 0.58);
		rough = mix(0.18, 0.07, max(lines, chip));
		em = (v2_interior_accent * star * 0.03 + prism * (0.015 + 0.06 * grazing + glint * 0.06)) * clamp(a, 0.0, 1.0);
		if (a < 0.003) { discard; }
	} else if (null_fallback) {
		// Build F: with V2 off, a single violet trench, without the target's legacy burn or soot halo.
		vec2 dd = vec2(dot(vE.xyz, t1), dot(vE.xyz, t2));
		float along = clamp(dot(q, dd), -vE.w, vE.w);
		float trench = length(q - dd * along) / R;
		float edge = (trench - 0.91) / 0.42;
		float lip = exp(-edge * edge) * (0.6 + 0.4 * n1);
		float cool = exp(-age / 4.0);
		alb = eclipse_sheath * (0.38 + lip * 0.44);
		em = eclipse_core * lip * (0.08 + 1.15 * cool) * smoothstep(0.0, 0.18, age);
		a = 1.0 - smoothstep(0.72, 2.5 + n1, trench);
		rough = 0.52;
	} else if (style == 1) {
		vec2 dd = vec2(dot(vE.xyz, t1), dot(vE.xyz, t2));
		float al = clamp(dot(q, dd), -vE.w, vE.w);
		float s = length(q - dd * al) / R;
		hd = s;
		float streak = fbm(vec2(dot(q, dd) / R * 0.4, s * 2.0) + seed);
		float charr = 1.0 - smoothstep(0.8, 3.2 + 1.6 * n1, s);
		alb = mix(vec3(0.05, 0.045, 0.04), vec3(0.012), smoothstep(3.0, 0.8, s));
		float cool = exp(-age / 3.0);
		float mol = exp(-max(s - 0.9, 0.0) * 2.4);
		em = heatRamp(cool * mol) * mol * cool * 5.0;
		// issue 1587: a dull cherry tail so the cut keeps a faint glow to about 10 s before it goes to cold char
		em += vec3(0.45, 0.05, 0.01) * mol * 0.5 * exp(-age / 6.0) * (1.0 - cool);
		alb += vec3(0.05, 0.035, 0.07) * smoothstep(1.4, 2.4, s) * (1.0 - smoothstep(2.4, 3.8, s)) * (1.0 - cool) * (0.5 + streak);
		a = max(charr * (0.7 + 0.3 * streak), mol * cool);
	} else if (style == 7) {
		vec2 g = q / (R * 0.11);
		vec2 gi = floor(g);
		vec2 gf = fract(g) - 0.5;
		float hh = h21(gi + seed);
		float sz = 0.1 + 0.22 * h21(gi + 11.3);
		float spot = hh > 0.62 ? smoothstep(sz, sz * 0.3, length(gf + (vec2(h21(gi + 3.1), h21(gi + 7.7)) - 0.5) * 0.6) * (0.8 + 0.4 * vnoise(q / R * 30.0))) : 0.0;
		float scratch = smoothstep(0.82, 0.97, fbm(vec2(dot(q, vec2(0.8, 0.6)) / R * 7.0, dot(q, vec2(-0.6, 0.8)) / R * 0.7) + seed));
		float fall = 1.0 - smoothstep(0.6, 1.3, u + (n1 - 0.5) * 0.3);
		a = (max(spot, scratch * 0.7) + 0.3 * n1) * fall;
		alb = mix(vec3(0.03), vec3(0.14, 0.135, 0.13), scratch * 0.6);
		em = vec3(1.0, 0.5, 0.15) * spot * exp(-age / 0.8) * 2.0 * fall;
	} else if (style == 8) {
		// the acid keeps eating for a few seconds (the patch spreads), then visibly stops: the wet edge goes matte inward
		float spread = mix(0.7, 1.0, smoothstep(0.0, 6.0, age));
		float ue = u / spread;
		float etch = fbm(q / R * 4.0 + seed + vec2(0.0, min(age, 6.0) * 0.05));
		float pits = smoothstep(0.58, 0.74, etch);
		float bub = smoothstep(0.72, 0.9, vnoise(q / R * 14.0 + vec2(scene_t * 0.7, -scene_t * 0.5) + seed)) * exp(-age / 8.0);
		float fall = 1.0 - smoothstep(0.55, 1.3, ue + (n1 - 0.5) * 0.4);
		float wet = exp(-age / 9.0);
		// issue 1877 (Ryan, Nov 24: the flat lime slab "looks a bit cheesy"): an etched burn, not a glowing patch. Dark
		// eaten pits in a crazed, corroded skin; only the wet rims of fresh pits keep a faint glow, and that is gone in a
		// few seconds. Issue 1693: the colours come from the struck hull's acid_tint (Eclipse violet, Chorus bile,
		// otherwise a neutral umber); the shape and the short decay are 1877's.
		float craze = 1.0 - smoothstep(0.0, 0.06, abs(fbm(q / R * 9.0 + seed * 1.3) - 0.5));
		float rimp = smoothstep(0.5, 0.6, etch) * (1.0 - pits);
		material_edge = rimp * fall;
		a = fall * (0.55 + 0.45 * max(pits, craze * 0.8));
		alb = acid_tint * mix(0.38, 0.045, max(pits, craze * 0.7));
		rough = mix(0.85, 0.35, wet * smoothstep(1.0, 0.4, ue) * pits);
		em = acid_tint * 4.0 * (rimp * 0.35 + bub * 0.3) * fall * exp(-age / 2.5);
	} else if (style == 9) {
		// ion: a branching electrical burn; fresh, arcs crawl it blue-white, then it sets as a dark etched fern
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		// safe mode: a cheaper burn (radial jagged streaks) instead of the full branching tree
		float spoke = 1.0 - abs(fbm(vec2(ang * 3.0 + seed, u * 2.0)) * 2.0 - 1.0);
		vec2 tr = vec2(mix(4.0, 0.0, smoothstep(0.8, 0.97, spoke)), 0.0);
#else
		vec2 tr = ionTree(q / R, seed);
#endif
		float line = 1.0 - smoothstep(0.6, 1.6, tr.x);
		float halo = (1.0 - smoothstep(1.0, 5.0, tr.x)) * 0.35;
		float core = 1.0 - smoothstep(0.0, 0.12, u);
		float fall = 1.0 - smoothstep(0.85, 1.05, u);
		a = (max(line, core * 0.85) + halo) * fall;
		alb = mix(vec3(0.03, 0.032, 0.04), vec3(0.008, 0.009, 0.012), line);
		rough = mix(0.85, 0.35, line);
		float live = exp(-age / 2.5);
		float crawl = step(0.5, vnoise(vec2(scene_t * 14.0 + tr.y * 3.0, dot(q, vec2(3.1, 1.7)) / R * 2.0)));
		em = vec3(0.5, 0.75, 1.0) * (line * (0.5 + 1.5 * mix(crawl, 0.5, fx_calm)) + core * 0.8) * live * 2.2 * fall;
		em += vec3(0.25, 0.4, 0.9) * line * 0.06 * exp(-age / 30.0);
	} else if (style == 10) {
		float sc = smoothstep(0.72, 0.95, fbm(vec2(q.x / R * 0.5, q.y / R * 9.0) + seed));
		a = sc * (1.0 - smoothstep(0.6, 1.1, u)) * 0.85 + 0.2 * (1.0 - smoothstep(0.3, 1.0, u));
		alb = mix(vec3(0.03), vec3(0.2, 0.19, 0.18), sc * 0.6);
		rough = 0.5;
	} else if (style == 13) {
		// stage scorch: soot fanning out in streaks over the plating, a darker burnt core, embers that cool to black
		float fan = fbm(vec2(ang * 2.5 + seed, u * 1.2 + seed));
		float reach = 0.55 + 0.45 * fan;
		a = (1.0 - smoothstep(reach * 0.6, reach, u)) * (0.75 + 0.25 * n1);
		alb = mix(vec3(0.05, 0.045, 0.04), vec3(0.008, 0.007, 0.006), smoothstep(reach, 0.15, u));
		rough = 0.92;
		float emb = smoothstep(0.7, 0.9, fbm(q / R * 6.0 + seed * 2.0)) * (1.0 - smoothstep(0.1, 0.5, u));
		em = vec3(1.0, 0.35, 0.06) * emb * vD.y * mix(0.25, 1.0, exp(-age / 6.0)) * 3.0;
	} else if (style == 16) {
		// R416 (1692 d) prism: a crystal star fracture, straight cracks and facet cells catching a spectral glint, no soot
		float cr = v2rays(q / R, 8.0, seed, 0.035);
		vec2 vc = v2cells(q / R * 3.2 + seed);
		float cell = (1.0 - smoothstep(0.0, 0.06, vc.x)) * (1.0 - smoothstep(0.5, 1.1, u));
		float fall = 1.0 - smoothstep(0.9, 1.6, u);
		material_edge = max(cr * fall, cell) * 0.75;
		a = max(cr * fall, cell * 0.7);
		alb = mix(vec3(0.22, 0.25, 0.3), vec3(0.75, 0.82, 0.9), max(cr, cell));
		rough = 0.1;
		vec3 spec = 0.5 + 0.5 * cos(6.2831853 * (vec3(0.0, 0.33, 0.67) + ang / 6.2831853 + vc.y));
		em = (vec3(0.85, 0.92, 1.0) * cr * 1.2 + spec * cell * 0.5) * mix(0.12, 1.0, exp(-age / 2.0)) * fall;
	} else if (style == 17) {
		// R416 (1692 d) star: a white-gold heat bloom that cools to bleached, glazed alloy (never a black soot ring)
		float cool = exp(-age / 2.5);
		float bloom = 1.0 - smoothstep(0.2, 1.3 + 0.3 * n1, u);
		a = bloom * (0.6 + 0.4 * n1);
		alb = mix(vec3(0.34, 0.31, 0.27), vec3(0.62, 0.58, 0.5), smoothstep(0.9, 0.2, u));
		rough = mix(0.6, 0.2, bloom);
		em = mix(vec3(1.0, 0.62, 0.25), vec3(1.0, 0.95, 0.82), cool) * bloom * (cool * 3.0 + 0.04);
	} else if (style == 18) {
		// R416 (1692 d) null lance: a narrow cold violet-black trench with a violet-white rim that fades
		vec2 dd = vec2(dot(vE.xyz, t1), dot(vE.xyz, t2));
		float al = clamp(dot(q, dd), -vE.w, vE.w);
		float s = length(q - dd * al) / R;
		hd = s;
		a = 1.0 - smoothstep(0.8, 1.6, s);
		alb = vec3(0.012, 0.008, 0.02);
		rough = 0.4;
		float sd = (s - 1.0) / 0.22;   // issue 2092: d * d, never pow of a possibly negative base
		em = vec3(0.62, 0.5, 1.0) * exp(-(sd * sd)) * (0.15 + 1.2 * exp(-age / 3.0));
	} else if (style == 12) {
		a = 0.4 * (1.0 - smoothstep(0.3, 1.0, u + (n1 - 0.5) * 0.4));
	} else {
		// craters, holes and breaches: char fanning out in streaks, slag, spall and cracks by style
		float fan = fbm(vec2(ang * 3.0 + seed, u * 0.8));
		float reach = (style == 3 ? 2.4 : (style == 4 ? 1.5 : 2.0)) * (0.7 + 0.6 * fan);
		float charr = 1.0 - smoothstep(0.6, reach, u);
		a = charr * 0.9;
		alb = mix(vec3(0.045, 0.04, 0.036), vec3(0.01), smoothstep(reach, 0.5, u));
		if (style == 2 || style == 3) {
			float cool = exp(-age / (style == 3 ? 4.5 : 1.6));
			float slag = smoothstep(0.55, 0.78, fbm(q / R * 3.0 + seed * 3.0)) * (1.0 - smoothstep(0.7, 1.35, u));
			// plasma burns light blue (Ryan, Oct 26): blue-white when fresh, deep blue as it sets, then dark glass
			vec3 pr = mix(vec3(0.08, 0.2, 0.55), vec3(0.45, 0.78, 1.0), smoothstep(0.0, 0.5, cool));
			pr = mix(pr, vec3(0.88, 0.96, 1.0), smoothstep(0.6, 1.0, cool));
			vec3 hc = style == 3 ? pr : heatRamp(cool * 0.8);
			slag *= 1.0 - smoothstep(0.3, 1.0, u);
			em = hc * slag * cool * (style == 3 ? 1.8 : 1.1);
			a = max(a, slag);
			rough = mix(rough, 0.25, slag);
			// slag runs: drips trailing down the plate from the crater
			float run = smoothstep(0.86, 1.0, 1.0 - abs(sin(q.x / R * 6.0 + seed * 4.0))) * smoothstep(0.6, 1.0, u) * (1.0 - smoothstep(1.0, 2.2, u)) * step(q.y, 0.0);
			a = max(a, run * 0.8);
			em += hc * run * cool * 1.5;
			if (style == 3) {
				// the splash's signature: a fan of droplet spots thrown out along the shot, dark first, freckling the skirt
				vec2 fd = normalize(vec2(dot(vE.xyz, t1), dot(vE.xyz, t2)) + vec2(1e-4, 0.0));
				float along = dot(q, fd) / R;
				float side = abs(dot(q, vec2(-fd.y, fd.x))) / R;
				float cone = smoothstep(0.75, 0.2, side / max(along, 0.05)) * smoothstep(0.8, 1.2, along) * (1.0 - smoothstep(2.4, 3.3, along));
				vec2 g = q / (R * 0.16);
				vec2 gi = floor(g);
				vec2 gf = fract(g) - 0.5;
				float dsz = 0.08 + 0.2 * h21(gi + seed + 2.0);
				float drop = h21(gi + seed) > 0.45 ? smoothstep(dsz, dsz * 0.4, length(gf + (vec2(h21(gi + 5.3), h21(gi + 9.1)) - 0.5) * 0.5)) : 0.0;
				drop *= cone;
				a = max(a, drop * 0.95);
				em += pr * drop * exp(-age / 1.5) * 2.0;
				rough = mix(rough, 0.2, drop);
			}
		}
		if (style == 4) {
			// a gauss entry: a pale stress ring with short radial cracks round a clean small hole (reads at fleet distance)
			// broken and uneven (spalled paint and stressed metal, never a clean drawn circle)
			float wob = fbm(vec2(ang * 2.0 + seed, seed * 3.0));
			float ring = smoothstep(1.15, 1.5, u + (wob - 0.5) * 0.5) * (1.0 - smoothstep(1.7, 2.6, u + (n1 - 0.5) * 0.9));
			ring *= smoothstep(0.3, 0.6, fbm(vec2(ang * 4.0, u * 2.0) + seed * 5.0));
			float crack = smoothstep(0.93, 1.0, 1.0 - abs(sin(ang * 7.0 + n1 * 4.0 + seed))) * smoothstep(1.0, 1.3, u) * (1.0 - smoothstep(1.4, 3.2, u + (wob - 0.5)));
			float pale = max(ring * 0.6, crack * 0.9);
			a = max(charr * 0.5, pale);
			alb = mix(alb, vec3(0.42, 0.43, 0.45), pale);
			rough = mix(rough, 0.3, pale);
			em = vec3(0.85, 0.92, 1.0) * pale * exp(-age / 0.6) * 1.5;
		}
		if (style == 5) {
			float crack = smoothstep(0.92, 1.0, 1.0 - abs(sin(ang * 7.0 + n1 * 3.0))) * (1.0 - smoothstep(0.8, 2.4, u));
			a = max(a, crack);
		}
	}
	// The halo (r4 review): every mark carries a wide, broken field in its own signature so it reads from the battle
	// camera, 170 units away, where the mark's own detail is a few pixels: soot round shells, torpedo holes and lance
	// cuts; dark blue glass freckles round plasma; a grey rash round flak; dark etch round acid; a blue-black
	// scorched fern field round ion burns; bright scraped metal round a ram; a pale spalled field round a gauss exit.
	float H = vH;
	float hs = 0.0;   // the halo's share of this pixel (soot is matte: no metal, little specular; r13)
	if (H > 0.05 && !null_fallback && !(wound_v2 == 4 && style != 16 && style != 17 && style != 18)) {
		float hb = fbm(q / R * (0.55 / max(H * 0.25, 0.5)) + seed * 1.7);
		float hn = fbm(q / R * (2.2 / max(H * 0.25, 0.5)) + seed * 3.1);
		float hu = hd / H + (hb - 0.5) * 0.35;
		float ha = (1.0 - smoothstep(0.25, 1.0, hu)) * (0.55 + 0.45 * hn);
		vec2 hq = q / (R * H);   // the plane in halo units (1 at the halo's edge)
		vec3 hc = vec3(0.016, 0.014, 0.013);
		float hr = 0.95;
		vec3 hem = vec3(0.0);
		float live = exp(-age / 4.0);
		if (style == 3) {
			// plasma: a glaze of dark blue glass with brighter slag freckles and a faint cold sheen that lasts
			float fr = smoothstep(0.5, 0.72, hn);
			hc = mix(vec3(0.012, 0.025, 0.055), vec3(0.05, 0.13, 0.26), fr);
			hr = mix(0.3, 0.12, fr);
			hem = vec3(0.3, 0.6, 1.0) * (0.03 + fr * (0.1 + 0.6 * live)) * (1.0 - smoothstep(0.2, 0.85, hu));
		} else if (style == 7) {
			// flak: salt and pepper, dark pits and bright chipped-metal specks, so the rash reads on light and dark hulls
			// alike (r6: a mid-grey rash vanished on the grey Voidsworn deck)
			// r8: round pocks of mixed sizes scattered off a jittered grid (r7 drew the grid cells themselves: square
			// pixels, a digital-camouflage look)
			vec2 fg = q / R * 5.5;
			vec2 fi = floor(fg);
			vec2 ff = fract(fg) - 0.5;
			float cellv = h21(fi + seed);
			vec2 jo = (vec2(h21(fi + seed + 3.7), h21(fi + seed + 8.1)) - 0.5) * 0.45;
			float rr = length(ff - jo) * (0.85 + 0.3 * vnoise(q / R * 40.0 + seed));
			float pr = 0.07 + 0.3 * pow(h21(fi + seed + 5.9), 2.0);
			float spot = smoothstep(pr, pr * 0.5, rr);
			// r12 (Opus): the pocks gather into one darker peppered patch (denser pits on a sooty ground), so the patch
			// reads as a whole from the battle camera instead of as isolated specks; a faint warm rim edges it (below)
			float pit = step(0.22, cellv) * step(cellv, 0.88) * spot;
			float chip = step(0.88, cellv) * spot;
			hc = vec3(0.03, 0.029, 0.028);
			hc = mix(hc, vec3(0.008), pit);
			hc = mix(hc, vec3(0.42, 0.41, 0.4), chip);
			ha = min(1.0, ha * 1.8) * mix(0.72, 1.0, max(pit, chip));
			hr = mix(0.95, 0.35, chip);
			// r18 (Muse audit B4.3): the signature at the battle camera is a dotted patch: coarse black pocks a fifth of
			// the halo across (a few pixels each at 170 units), a few still glowing, over the fine pepper
			vec2 cg = hq * 5.0;
			vec2 ci = floor(cg);
			vec2 cf = fract(cg) - 0.5;
			float cv = h21(ci + seed + 17.0);
			vec2 cj = (vec2(h21(ci + seed + 2.3), h21(ci + seed + 6.1)) - 0.5) * 0.4;
			float cdot = smoothstep(0.3, 0.16, length(cf - cj)) * step(0.3, cv) * (1.0 - smoothstep(0.55, 0.85, length(hq)));
			hc = mix(hc, vec3(0.005), cdot);
			ha = max(ha, cdot);
			hem += vec3(1.0, 0.42, 0.1) * cdot * step(0.78, cv) * (0.3 * exp(-age / 300.0) + 0.9 * live);
		} else if (style == 8) {
			float pit = smoothstep(0.58, 0.72, hn);
			hc = acid_tint * mix(0.29, 0.055, pit);
			hr = mix(0.9, 0.4, exp(-age / 9.0) * pit);
			hem = acid_tint * 4.0 * pit * 0.12 * exp(-age / 2.5);
			// r18 (Muse audit B4.3): the signature is a stain with drips running off it, down the hull side (or
			// aft along a deck), long enough to read as streaks from the battle camera
			vec3 dn = vec3(0.0, -1.0, 0.0);
			vec2 gd = vec2(dot(dn, t1), dot(dn, t2));
			if (length(gd) < 0.3) { gd = vec2(dot(vec3(-1.0, 0.0, 0.0), t1), dot(vec3(-1.0, 0.0, 0.0), t2)); }
			gd = normalize(gd + vec2(1e-4, 0.0));
			float along = dot(hq, gd);
			float acr = dot(hq, vec2(-gd.y, gd.x));
			float lane = vnoise(vec2(acr * 8.0 + seed * 3.0, seed));
			float drip = smoothstep(0.55, 0.75, lane) * smoothstep(-0.05, 0.1, along) * (1.0 - smoothstep(0.35 + 0.6 * lane, 1.1, along)) * (1.0 - smoothstep(0.3, 0.55, abs(acr)));
			float stain = 1.0 - smoothstep(0.12, 0.42, length(hq) + (hn - 0.5) * 0.25);
			float ac2 = max(drip, stain);
			// issue 1877: the stain and drips are dark corroded runs, not a lasting glow
			hc = mix(hc, acid_tint * 0.13, ac2 * 0.85);
			ha = max(ha, max(drip * 0.9, stain));
			hem += acid_tint * 4.0 * drip * 0.15 * exp(-age / 2.5);
		} else if (style == 9) {
			hc = vec3(0.012, 0.015, 0.03);
			hem = vec3(0.3, 0.5, 1.0) * smoothstep(0.62, 0.8, hn) * (0.03 + 0.5 * live);
			// r18 (Muse audit B4.3): the signature is a starburst, seven jagged spokes out to the halo's edge, dark with a
			// cold blue glow along them, a shape no other weapon leaves
			float ang2 = atan(hq.y, hq.x);
			float rr2 = length(hq);
			float sector = floor((ang2 + PI) / TAU * 7.0);
			float acen = (sector + 0.5) / 7.0 * TAU - PI + (h21(vec2(sector, seed)) - 0.5) * 0.5;
			float jag = (vnoise(vec2(rr2 * 10.0, sector * 3.1 + seed)) - 0.5) * 0.3;
			float dang = abs(mod(ang2 - acen - jag + PI, TAU) - PI) * max(rr2, 0.05);
			float spoke = (1.0 - smoothstep(0.035, 0.07, dang)) * smoothstep(0.06, 0.14, rr2) * (1.0 - smoothstep(0.55 + 0.4 * h21(vec2(sector, seed + 3.0)), 1.0, rr2));
			hc = mix(hc, vec3(0.004, 0.006, 0.02), spoke);
			ha = max(ha, spoke);
			hem += vec3(0.4, 0.62, 1.0) * spoke * (0.35 * exp(-age / 300.0) + 1.0 * live);
		} else if (style == 10) {
			// a ram scrapes the paint off: bright streaked bare metal, no soot. r18 (Muse audit B4.3): long bright
			// gouges along the ship's length, wide and pale enough to read from the battle camera, still hot at first
			vec2 sdv = vec2(dot(vec3(1.0, 0.0, 0.0), t1), dot(vec3(1.0, 0.0, 0.0), t2));
			if (length(sdv) < 0.3) { sdv = vec2(1.0, 0.0); }
			sdv = normalize(sdv);
			float al = dot(hq, sdv);
			float ac = dot(hq, vec2(-sdv.y, sdv.x));
			float st = smoothstep(0.5, 0.78, fbm(vec2(al * 1.2, ac * 8.0) + seed)) * (1.0 - smoothstep(0.45, 0.85, abs(ac)));
			hc = mix(vec3(0.05), vec3(0.62, 0.6, 0.57), st);
			hr = mix(0.7, 0.25, st);
			ha = max(ha * 0.6, st);
			hem += vec3(1.0, 0.55, 0.25) * st * 0.6 * live;
		} else if (style == 5) {
			hc = mix(vec3(0.03), vec3(0.3, 0.3, 0.31), smoothstep(0.55, 0.8, hn));
			hr = 0.5;
		} else if (style == 1) {
			// lance: soot along the cut, with temper colours (straw, purple, blue) banding the metal near it
			float tb = clamp(hd / max(H * 0.45, 1.0), 0.0, 1.0);
			vec3 temper = mix(vec3(0.16, 0.12, 0.05), vec3(0.09, 0.05, 0.12), smoothstep(0.2, 0.55, tb));
			temper = mix(temper, vec3(0.04, 0.06, 0.14), smoothstep(0.55, 0.9, tb));
			hc = mix(temper, vec3(0.014), smoothstep(0.75, 1.0, tb) * 0.7);
			hr = 0.45;
		}
		if (style == 16) { hc = vec3(0.3, 0.34, 0.4); hr = 0.15; }
		else if (style == 17) { hc = vec3(0.3, 0.27, 0.22); hr = 0.4; }
		else if (style == 18) { hc = vec3(0.02, 0.012, 0.035); hr = 0.4; hem += vec3(0.5, 0.4, 0.9) * smoothstep(0.62, 0.8, hn) * 0.05; }
		// r8 (Opus): every mark carries a short-lived glowing scorch, broken by the halo noise, in the weapon's own
		// heat colour, so a fresh hit reads from the battle camera even on a frigate. It comes up softly over a quarter
		// second and cools over several (no flash: it never jumps, so the flash budget is untouched). The soot under
		// it is darker and denser than before as well.
		vec3 sc = vec3(1.0, 0.4, 0.1);
		float scl = 6.0;
		float sk = 1.0;
		if (style == 1) { sc = vec3(1.0, 0.48, 0.14); scl = 5.0; }
		else if (style == 3) { sc = plasma_damage; scl = 6.0; }
		else if (style == 8) { sc = acid_tint * 4.0; scl = 2.5; sk = 0.45; }
		else if (style == 9) { sc = ion_damage; scl = 6.0; sk = 1.3; }
		else if (style == 7) { sk = 1.0; scl = 6.0; }
		else if (style == 6) { scl = 9.0; sk = 1.2; }
		else if (style == 10) { sc = vec3(1.0, 0.55, 0.25); scl = 5.0; sk = 1.1; }
		else if (style == 12 || style == 13) { sk = 0.0; }
		else if (style == 16) { sc = prism_damage; scl = 3.0; }
		else if (style == 17) { sc = vec3(1.0, 0.85, 0.5); scl = 5.0; }
		else if (style == 18) { sc = vec3(0.6, 0.45, 1.0); scl = 4.0; }
		// ... and a dim glow that lingers for most of a minute, so a hit ship still shows its hits from the battle camera
		// r16: the scorch is brief and tight (r9-r15 kept a wide orange wash for most of a minute that flattened whole
		// panels of a frigate in close-up); what lasts is the darker matte char and the thin edge ring below
		float sglow = smoothstep(0.0, 0.25, age) * exp(-age / scl) * sk;
		float sband = (1.0 - smoothstep(0.1, 0.42, hu)) * (0.35 + 0.65 * smoothstep(0.42, 0.68, hn));
		hem += sc * sband * sglow * 2.0;
		if (style != 10 && style != 7 && style != 16 && style != 17) { hc *= 0.7; ha = min(1.0, ha * 1.25); }
		// r12 (Opus): plasma, shell and gauss scars stay stronger once cooled: darker, denser char
		if (style == 2 || style == 3 || style == 4 || style == 5) { hc *= 0.6; ha = min(1.0, ha * 1.3); }
		if (style == 6 || style == 5) {
			// torn holes keep a dull ember ring for a long while, so a hit ship still shows where it was holed
			hem += vec3(1.0, 0.32, 0.06) * smoothstep(0.62, 0.8, hn) * (1.0 - smoothstep(0.15, 0.5, hu)) * (0.08 + 0.5 * live) * exp(-age / 40.0);
		}
		float at = a + ha * (1.0 - a);
		hs = style == 10 ? 0.0 : ha * (1.0 - a) / max(at, 1e-4);
		alb = (alb * a + hc * ha * (1.0 - a)) / max(at, 1e-4);
		rough = mix(hr, rough, a / max(at, 1e-4));
		em += hem * ha * (1.0 - a);
		a = at;
		// r12 (Opus): a dim broken edge that lasts the battle (about five minutes to half), so a cooled plasma, shell,
		// gauss or flak scar still shows from the battle camera: round the char for the craters and holes, round the
		// outside of the peppered patch for flak. It comes up with the scorch, never jumps (no flash).
		float le = 0.0;
		vec2 eb = vec2(0.25, 0.45);
		if (style == 2) { le = 0.32; }
		else if (style == 3) { le = 0.36; }
		else if (style == 4 || style == 5) { le = 0.3; }
		else if (style == 7) { le = 0.5; eb = vec2(0.55, 0.8); }
		// r17: and a small smouldering core that lasts the battle, tight round the mark's centre, so a frigate still
		// carries its hits from the battle camera without the wide wash of r9-r15
		float lc = (style == 2 || style == 3 || style == 4 || style == 5 || style == 7) ? 0.7 : (style == 9 ? 0.4 : 0.0);
		if (lc > 0.0) {
			float core = (1.0 - smoothstep(0.04, 0.22, hu)) * (0.5 + 0.5 * smoothstep(0.35, 0.65, hn));
			em += sc * core * lc * smoothstep(0.0, 0.25, age) * exp(-age / 300.0);
		}
		if (le > 0.0) {
			float ew = (eb.y - eb.x) * 0.3;
			float edge = smoothstep(eb.x, eb.x + ew, hu) * (1.0 - smoothstep(eb.y - ew, eb.y, hu));
			edge *= 0.35 + 0.65 * smoothstep(0.42, 0.66, hn);
			em += sc * edge * le * 0.6 * ha * smoothstep(0.0, 0.25, age) * exp(-age / 420.0);
		}
	}
	if (style == 15 && wound_v2 != 4) {
		vec2 dd = vec2(dot(vE.xyz, t1), dot(vE.xyz, t2));
		float along = clamp(dot(q, dd), -vE.w, vE.w);
		float trench = length(q - dd * along) / R;
		alb = vec3(0.008, 0.006, 0.009);
		a = 1.0 - smoothstep(0.7, 1.5, trench);
		float td = (trench - 0.9) / 0.2;
		em = glow * 0.06 * exp(-(td * td));
	}
	if (a < 0.003 && dot(em, vec3(1.0)) < 0.003) { discard; }
	// R416 (Nov 24, Ryan's yes): the old Chorus magenta veins, Glasswright sine web and Eclipse square grid are retired
	if (wound_v2 >= 0 && style != 16 && style != 17 && style != 18) {
		// R416 3 and 5: each faction's marks in its own matter. Sunward keeps the dark soot and ember. Directorate: cool
		// steel scorch, a pale-blue electrical burn, no orange. Hullbreakers: heavy soot, rust grime, red-amber slag.
		// Chorus: cracked chitin flakes over umber and maroon-brown hide, no soot, no magenta. Glasswrights: straight
		// fracture planes that catch the light, no soot, no black, no sine webs. Eclipse: a stepped obsidian chip with a
		// thin cold violet-white seam, no grid, no green, no soot wash.
		float lum = dot(em, vec3(0.3, 0.5, 0.2));
		if (wound_v2 == 1) {
			em = vec3(lum) * vec3(0.55, 0.78, 1.0);
			alb = mix(alb, v2_scorch_col, 0.5 * hs);
		} else if (wound_v2 == 2) {
			alb = mix(alb * vec3(1.2, 0.88, 0.72), v2_scorch_col, 0.4 * hs);
			em = vec3(lum) * vec3(1.0, 0.32, 0.08);
			a = min(1.0, a * 1.15);
		} else if (wound_v2 == 3) {
			vec2 vc = v2cells(q / R * 2.6 + seed);
			float crack = 1.0 - smoothstep(0.0, 0.07, vc.x);
			float flake = step(0.62, vc.y) * (1.0 - smoothstep(0.4, 1.0, u));
			alb = mix(vec3(0.20, 0.13, 0.07), vec3(0.17, 0.065, 0.04), n1);
			alb = mix(alb, vec3(0.62, 0.55, 0.38), max(crack * 0.85, flake * 0.6));
			a *= 0.3 + 0.7 * max(crack, flake);
			rough = 0.3;
			em = v2_interior_accent * crack * 0.05 * (0.8 + 0.2 * sin(scene_t * 2.3 + seed)) * a;
			hs = 0.0;
		} else if (wound_v2 == 5) {
			float st = max(abs(q.x), abs(q.y)) / R;
			st += (n1 - 0.5) * 0.13;
			float step3 = floor(st * 3.0);
			float lip = smoothstep(0.68, 0.76, st) * (1.0 - smoothstep(0.79, 0.89, st));
			material_edge = lip;
			alb = v2_interior_lift * mix(0.36, 0.70, clamp(step3 / 2.0, 0.0, 1.0));
			a *= 1.0 - smoothstep(0.82, 0.94, st);
			rough = 0.68;
			em = v2_interior_accent * lip * 0.16;
			hs = 1.0; // low reflectance for the chip, not a soot mask
		}
		if (v2_soot <= 0.01 && wound_v2 != 5) { hs = 0.0; }
	}
	if (style == 14 && wound_v2 != 4) {
		float rg = (u - 0.9) / 0.05;
		float ridge = exp(-(rg * rg));
		alb = wound_kind == 1 ? vec3(0.24, 0.21, 0.12) : (wound_kind == 2 ? vec3(0.5, 0.55, 0.64) : vec3(0.16, 0.18, 0.2));
		a = (1.0 - smoothstep(0.88, 1.0, u)) * (wound_kind == 1 ? smoothstep(0.0, 3.0, age) : 0.7);
		em = glow * ridge * 0.035;
		if (wound_kind == 3) {
			float panel = floor((q.x / R + 1.0) * 2.0);
			float reboot = smoothstep(panel * 0.3, panel * 0.3 + 0.5, age);
			em += glow * ridge * reboot * 0.05;
		}
	}
	// R466: the glow at a fresh weapon wound's edge fades after 2.5 s. It rides the scar on actual hull geometry.
	// Section damage and dents leave their own cues unchanged.
	if (age < 2.5 && ((style >= 1 && style <= 9) || style >= 16)) {
		vec2 along = vec2(dot(vE.xyz, t1), dot(vE.xyz, t2));
		float cut = length(q - along * clamp(dot(q, along), -vE.w, vE.w)) / R;
		float edge_at = (vE.w > 0.0 ? cut : u) + (n1 - 0.5) * 0.32;
		float width = clamp(fwidth(edge_at) * 0.8, 0.11, 0.32);
		float edge = 1.0 - smoothstep(width * 0.35, width, abs(edge_at - 0.85));
		if (material_edge >= 0.0) { edge = material_edge; }
		float cool = smoothstep(0.0, 0.24, age) * (1.0 - smoothstep(0.45, 2.5, age));
		vec3 edge_glow = glow;
		if (style == 8) { edge_glow = acid_tint * 4.0; }
		else if (wound_kind == 3) { edge_glow = vec3(0.72, 0.5, 1.0); }
		else if (style == 3) { edge_glow = plasma_damage; }
		else if (style == 9) { edge_glow = ion_damage; }
		else if (style == 16) { edge_glow = prism_damage; }
		else if (style == 18) { edge_glow = vec3(0.62, 0.5, 1.0); }
		em += edge_glow * edge * cool * smoothstep(0.27, 0.59, n1) * 1.45;
	}
	ALBEDO = alb;
	ALPHA = clamp(a, 0.0, 1.0);
	ROUGHNESS = rough;
	// r13: soot and char are matte and barely reflect; the old flat metallic 0.35 let the key light's glancing sheen turn
	// a dark halo light grey on the PC frigate, so the darkening never showed
	METALLIC = mix(0.35, 0.0, hs);
	SPECULAR = mix(0.5, 0.1, hs);
	if (wound_v2 == 4 && style != 16 && style != 17 && style != 18) {
		// Issue 4048: glass fractures (including repaired glass scars) are vitreous: no metal, a clear sheen.
		METALLIC = 0.0;
		SPECULAR = 0.65;
	}
	if (wound_v2 == 0) {
		// Issue 2966 r12b + polish: burnt Sunward slag and soot stay dark matte charcoal crust with specular AA.
		vec3 mk_dn = fwidth(NORMAL);
		ALBEDO *= 0.68;
		ROUGHNESS = sqrt(clamp(max(rough, 0.8) * max(rough, 0.8) + min(2.0 * dot(mk_dn, mk_dn), 0.35), 0.0, 1.0));
		METALLIC = min(METALLIC, 0.08);
		SPECULAR = min(SPECULAR, 0.2);
	}
	EMISSION = em * fx_gain * clamp(fx_power, 0.0, 1.0);
}
"""

# R416 5.3 (issue 1741, Wounds V2 only): the one interior shader for authored inside surfaces (decks, bulkheads, rooms,
# organs, bone hoops, light cores) once a ship is holed or dying; intact ships keep their own material. Kit surfaces
# keep their UV-mapped normal and ORM finish. Only Chorus uses a projected organic pattern in the hull frame. Live
# (fx_wreck 0), only what an open mouth looks into is lifted out of the dark (fx_mouths, the same list the hull's cut
# uses); fx_mouth_count < 0 lifts it all (a wreck piece). fx_wreck 1 settles it into the faction's own wreck look.
const INTERIOR := """
shader_type spatial;
render_mode cull_disabled, fog_disabled;
""" + COMMON + RUPTURE.TISSUE + RUPTURE.INTERIOR_TISSUE + RUPTURE.SECTION + RUPTURE.SECTION_UNIFORMS + RUPTURE.SECTION_DEPTH + """
uniform vec4 base_albedo : source_color = vec4(0.5, 0.5, 0.5, 1.0);
uniform sampler2D base_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 base_emission : source_color = vec4(0.0);
uniform float base_emission_energy = 1.0;
uniform sampler2D base_em_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D base_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_normal = false;
uniform sampler2D base_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_orm = false;
uniform bool stock_trim = false;
uniform vec2 cavity_light = vec2(0.0); // reflected stock and local light from the faction cut palette
// Issue 2966 r6: a modelled lens or core keeps this share of its own emission map on a powered-down wreck.
uniform float fixture_floor = 0.0;
// Issue 2966 r10b (Board on R556/R555: R420's 0.25 is art direction, not flash comfort): an open-bay lamp lens is a
// small HDR light like the core, so it reads as glowing even under the battle key. lamp_hdr scales its own emission map.
uniform float lamp_hdr = 1.0;
const vec3 LAMP_DEEPEN = vec3(1.0, 0.7, 0.45);
const float WRECK_SHADOW_FILL = 0.22;   // issue 2966 r2: dark forged-iron cavity fill (~1/5 of lit deck) so shadow ribs read clearly without pale wash
uniform float base_metal = 0.0;
uniform float base_rough = 0.8;
// Fable review B3: the surface's role (0 wall, deck, frame or machinery; 1 bone; 2 core; 3 glass; 4 organ or gland) and
// whether its colour came from the faction role table (Interior Kit V2, PR 1763) and so is kept, not replaced
uniform int role = 0;
uniform bool trusted = false;
uniform int wound_v2 = 0;
uniform vec3 v2_scorch_col = vec3(0.1);
uniform vec3 v2_rim_metal = vec3(0.6);
uniform vec3 v2_interior_lift = vec3(0.3);
uniform vec3 v2_interior_accent = vec3(1.0, 0.5, 0.15);
uniform vec3 v2_rupture_chitin = vec3(0.0);
uniform vec3 v2_rupture_tissue = vec3(0.0);
uniform vec3 v2_rupture_tissue_edge = vec3(0.0);
uniform vec3 v2_rupture_ichor = vec3(0.0);
uniform int section_role = 0;
uniform vec3 v2_bone;
uniform vec3 v2_organ;
uniform int rupture_structure = 0; // muscle, membrane, sac, vessel. The existing bone role selects chitin.
uniform float v2_wall_max = 0.11;   // the faction's interior wall guide (R420 0.11; Glasswrights 0.45, Ryan Nov 24), never a clamp (R555)
uniform bool v2_wall_debug = false; // look sheets only: tint walls brighter than v2_wall_max
uniform float v2_rough = 0.6;
uniform float v2_soot = 1.0;
uniform float v2_wreck_soot = 0.3;
uniform float tri_scale = 1.0;
uniform mat4 fx_hull_frame;
uniform int fx_mouth_count = 0;
uniform int fx_bowl_count = 0;   // issue 3019 run 2: the first mouths are heavy-wound bowls
uniform vec4 fx_mouths[64];
uniform vec4 fx_axes[64];
uniform vec4 fx_tangents[64];
uniform vec4 fx_shapes[64];
uniform float fx_wreck = 0.0;
uniform float fx_wreck_t0 = -1.0;   // the death moment (scene_t): the wreck look settles in over 4 s from it; < 0 at once
uniform float fx_power = 1.0;
varying vec3 vP;
varying vec3 vN;
// Only the approved Chorus flesh uses projected fibre and veins.
float filtered_line(float x, float w, float span) {
	float aa = max(0.5 * span, 0.001);
	return (1.0 - smoothstep(max(0.0, w - aa), w + aa, abs(fract(x + 0.5) - 0.5)))
		* (1.0 - smoothstep(0.16, 0.5, span));
}
vec4 tissue_pattern(vec2 uv, vec2 span) {
	float fibre = 0.5 + 0.5 * sin(uv.x * 1.75 + sin(uv.y * 0.52) * 1.05);
	float detail = 1.0 - smoothstep(0.3, 1.25, dot(span, vec2(1.75, 0.55)));
	float fold = (fibre - 0.5) * detail;
	float vein = filtered_line(uv.y * 0.14 + sin(uv.x * 0.44) * 0.24, 0.06, dot(span, vec2(0.11, 0.14)));
	return vec4(1.0 + 0.42 * fold, (0.5 - fold) * 0.36, vein * 0.55, 0.04);
}
void vertex() {
	vP = (fx_hull_frame * vec4(VERTEX, 1.0)).xyz;
	vN = normalize(mat3(fx_hull_frame) * NORMAL);
}
void fragment() {
	// WRECK_BACK_DEPTH (INTERIOR_WRECK only; live rooms keep early depth)
	// how open this spot is to the outside: near an open mouth and below it
	float open_f = fx_mouth_count < 0 ? 1.0 : 0.0;
	float near = 0.0;
	float live_depth = 0.52;
	for (int i = 0; i < 64; i++) {
		if (i >= fx_mouth_count) { break; }
		vec3 d = vP - fx_mouths[i].xyz;
		float R = max(fx_mouths[i].w, 1e-4);
		float d2 = dot(d, d);
		if (d2 >= (5.5 * R) * (5.5 * R)) { continue; }
		float dist = sqrt(d2);
		float h = dot(d, fx_axes[i].xyz);
		// Issue 3019 run 2: nothing built inside may cross a heavy wound's bowl: cut it inside the bowl's own mouth (the
		// hull's round mouth with its three phases) out to its tucked rim at 1.2, down to the cut depth.
		// Run 3: up to 1.6 R over the mouth, like the hull cut, so no shelf or tab is left across the top (Neon look r2).
		if (i < fx_bowl_count && h > -fx_axes[i].w && h < R * 1.6) {
			float bx = dot(d, fx_tangents[i].xyz);
			float by = dot(d, cross(fx_axes[i].xyz, fx_tangents[i].xyz));
			float ba = abs(bx) + abs(by) > 0.00001 ? atan(by, bx) : 0.0;
			vec4 bs = fx_shapes[i];
			// Run 7: out past the broken plate outline too (it chips up to 0.2 R beyond the round mouth).
			if (length(vec2(bx, by)) < R * (0.2 + 1.2 * (1.0 + 0.16 * sin(3.0 * ba + bs.y) + 0.09 * sin(5.0 * ba + bs.z) + 0.05 * sin(9.0 * ba + bs.w)))) { discard; }
		}
		float o = (1.0 - smoothstep(R * 1.4, R * 5.5, dist)) * (1.0 - smoothstep(R * 0.2, R * 0.6, h));
		if (o > open_f) { live_depth = clamp(-h / R, 0.0, 1.0); }
		open_f = max(open_f, o);
		near = max(near, 1.0 - smoothstep(0.0, R * 3.0, dist));
	}
	vec3 p = vP * tri_scale;
	vec3 span = fwidth(p);
	vec4 r = vec4(1.0, 0.0, 0.0, 0.0);
	// Behind closed plating, keep the unlit trim without running the procedural material.
	// A short blend keeps the edge of the mouth's influence from tracing a new seam.
	if (open_f > 0.0 && wound_v2 == 3) {
		vec3 w = vN * vN;
		w *= w;
		w /= max(w.x + w.y + w.z, 1e-4);
		// Ignore projections contributing under 0.4 percent, then re-normalize the survivors.
		w *= step(vec3(0.004), w);
		vec4 pattern = vec4(0.0);
		if (w.x > 0.0) { pattern += tissue_pattern(p.zy, span.zy) * w.x; }
		if (w.y > 0.0) { pattern += tissue_pattern(p.xz, span.xz) * w.y; }
		if (w.z > 0.0) { pattern += tissue_pattern(p.xy, span.xy) * w.z; }
		r = mix(r, pattern / max(w.x + w.y + w.z, 1e-4), smoothstep(0.0, 0.08, open_f));
	}
	if (role == 1 || role == 2 || role == 3) { r.z = 0.0; }   // bone, cores and glass carry no glowing pattern lines
	if (role == 1) { r.y *= 0.4; }
	vec3 tex = texture(base_tex, UV).rgb;
	vec3 baked = base_albedo.rgb * tex;
	bool chitin = wound_v2 == 3 && role == 1 && v2_rupture_chitin.r > 0.0;
	bool organic = wound_v2 == 3 && role != 1 && v2_rupture_tissue.r > 0.0;
	float grain = clamp(0.55 * r.x + 0.225 * sin(vP.x * 7.3 + vP.y * 4.2 + vP.z * 12.9), 0.0, 1.0);
	float ao = 1.0 - r.y * 0.65;
	float wr = clamp(fx_wreck, 0.0, 1.0) * (fx_wreck_t0 < 0.0 ? 1.0 : smoothstep(0.0, 4.0, scene_t - fx_wreck_t0));
	// Fable review B3: the pattern multiplies over the surface instead of replacing it. A role-table surface keeps its own
	// colour and trim; an older diagram-coloured surface keeps only its texture's light and dark (luma against the
	// texture's own mean, its last mip), in the faction's interior colour, so no diagram hue leaks into a breach
	float detail = 1.0;
	if (!trusted || chitin || organic) {
		float tl = dot(tex, vec3(0.2126, 0.7152, 0.0722));
		float tm = dot(textureLod(base_tex, UV, 14.0).rgb, vec3(0.2126, 0.7152, 0.0722));
		detail = clamp(tl / max(tm, 0.02), 0.4, 1.8);
	}
	vec3 hue = v2_interior_lift;
	if (role == 1) { hue = v2_bone; }                       // dry weathered bone, never flesh
	else if (role == 2) { hue = v2_interior_lift * 0.6; }                  // a core's housing is dark; its light does the work
	else if (role == 4 && wound_v2 == 3) { hue = v2_organ; }   // wet crimson-umber organ
	vec3 surf = trusted ? baked : hue * detail;
	if (chitin) { surf = v2_rupture_chitin * mix(0.38, 1.0, smoothstep(0.4, 1.8, detail)); }
	if (organic && role == 4) {
		surf = tissue_albedo(v2_rupture_tissue, v2_rupture_tissue_edge, 0.15, grain) * mix(0.7, 1.05, detail / 1.8);
	}
	vec3 lit = surf * mix(1.0, r.x * ao, trusted ? 0.5 : 1.0);
	bool dressed = (chitin || organic) && fx_wreck > 0.0 && dot(rupture_depth_plane.xyz, rupture_depth_plane.xyz) > 0.0;
	float wet_layer = 0.0;
	if (dressed) {
		float depth = section_depth(rupture_depth_plane, vP, live_depth);
		vec3 layers = tissue_structure(p * 0.9);
		float folds = clamp(0.55 * layers.x + 0.25 * grain + 0.20 * (detail / 1.8), 0.0, 1.0);
		float membrane = rupture_structure == 1 ? 0.87 : (rupture_structure == 2 ? 0.38 : 0.17);
		float vessel = rupture_structure == 3 ? 1.0 : max(layers.y * 0.58, r.z);
		float pool = rupture_structure == 2 ? layers.z * (1.0 - layers.x) * 0.54 : 0.0;
		ao *= tissue_occlusion(depth, folds);
		vec3 tissue = tissue_albedo(v2_rupture_tissue, v2_rupture_tissue_edge,
			membrane * (1.0 - depth * 0.6), folds) * mix(0.63, 1.17, detail / 1.8);
		tissue = mix(tissue * (1.0 - vessel * 0.40), v2_rupture_ichor * 0.72, pool);
		lit = (chitin ? surf : tissue) * mix(0.52, 1.0, ao);
		wet_layer = smoothstep(0.30, 0.82, folds + membrane * 0.22 + pool * 0.5 + vessel * 0.10);
	}
	// Keep a little pearl in the deep room, below the brighter shell steps. Full-face fill reads as a solid pane.
	float glass_reveal = wound_v2 == 4 && fx_wreck == 0.0 ? smoothstep(0.04, 0.32, open_f) : 0.0;
	vec3 glass_pearl = vec3(0.0);
	if (glass_reveal > 0.0) {
		glass_pearl = v2_interior_lift * (0.32 + 0.12 * r.x);
		lit = mix(lit, glass_pearl, glass_reveal);
		open_f = max(open_f, glass_reveal);
	}
	vec3 wreck = lit * (1.0 - v2_wreck_soot);
	if (wound_v2 == 3) {
		if (dressed) {
			wreck = lit;
		} else if (chitin) {
			wreck = lit * 0.84;
		} else if (organic) {
			wreck = tissue_albedo(v2_rupture_tissue, v2_rupture_tissue_edge, 0.30 * ao, grain) * r.x * ao;
		} else if (role == 1) {
			wreck = mix(lit, vec3(0.12, 0.10, 0.075) * r.x, 0.35);
		} else {
			// Umber in the furrows, deep crimson on the fibres. Keep the source shading, not its hue.
			vec3 tissue = mix(vec3(0.048, 0.027, 0.017), vec3(0.078, 0.019, 0.013), smoothstep(0.79, 1.21, r.x));
			float shade = clamp(dot(surf, vec3(1.0)) / max(dot(v2_interior_lift, vec3(1.0)), 1e-3), 0.6, 1.4);
			wreck = tissue * (shade * r.x * ao);
		}
	}
	if (wound_v2 == 4) { wreck = mix(lit, v2_rim_metal * vec3(1.0, 0.97, 0.93) * 0.4 * (0.6 + 0.4 * r.x), 0.4); }   // pale frosted pearl glass, never dark grey (Ryan Nov 24)
	lit = mix(lit, wreck, wr);
	// The open-bay kit has real plates, ribs and lamps. Sunward open bays add cavity shadowing,
	// forged-iron soot mottling, and dark break-edge charring right at the rupture plane.
	// Untagged rooms and unpainted liners keep the older section fallback.
	vec4 section_finish = vec4(1.0, 0.5, 0.0, 0.0);
	float tear_char = 0.0;
	float bay_depth = section_depth(rupture_depth_plane, vP, live_depth);
	bool structural = section_role == 2 || section_role == 4;
	bool bone = wound_v2 == 3 && role == 1;
	float grazing = clamp(1.0 - abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float sheen = grazing * grazing * grazing;
	// Read the authored cavities once, before branching on exposure.
	vec3 trim_sample = has_orm ? texture(base_orm, UV).rgb : vec3(1.0, base_rough, base_metal);
	float wr_eff = wr;
	if (stock_trim && open_f > 0.0) {
		float depth = bay_depth;
		if (wound_v2 == 0) {
			// On a split wreck, blast soot lands right away instead of waiting 4 s (showcase is at split + 2 s).
			float w_now = clamp(fx_wreck, 0.0, 1.0);
			wr_eff = max(wr, 0.55 * w_now);
			float extra_wr = clamp(wr_eff - wr, 0.0, 1.0);
			lit *= 1.0 - extra_wr * v2_wreck_soot * 0.40;
			float soot_n = 0.5 + 0.5 * sin(vP.x * 5.7 + sin(vP.y * 8.3 + vP.z * 6.1) * 1.4) * sin(vP.z * 7.1 - vP.y * 4.9);
			float soot_fine = 0.5 + 0.5 * sin(vP.x * 16.3 - vP.z * 13.7 + vP.y * 11.1);
			// Concentrate deep blast-scorch darkening toward the rupture core while keeping deeper decks/ribs legible.
			tear_char = (1.0 - smoothstep(0.0, 0.36 + 0.14 * soot_n, depth)) * (0.50 + 0.42 * soot_n);
			float char_w = tear_char * (fx_wreck > 0.0 ? 0.68 : 0.42);
			lit = mix(lit, v2_scorch_col * 0.22, char_w);
			lit *= mix(1.06, 0.58, smoothstep(0.08, 1.0, depth));
			lit *= mix(0.80, 1.10, 0.65 * soot_n + 0.35 * soot_fine);
			if (has_orm) {
				float trim_ao = trim_sample.r;
				lit *= mix(0.82, 1.0, trim_ao);
			}
			// Keep forged structural ribs and machinery housings readable against recessed wall/deck panels.
			if (section_role == 2) { lit *= 1.24; }
			else if (section_role == 4) { lit *= 1.14; }
		} else if (wound_v2 == 2) {
			// Ashfall oxide collects in the rolled grain and deep countersinks.
			float pits = 1.0 - trim_sample.r;
			float oxide = clamp(0.78 * trim_sample.g + 0.55 * pits - 0.24 * tex.r, 0.0, 1.0);
			tear_char = (1.0 - smoothstep(0.03, 0.32 + 0.28 * oxide, depth)) * (0.58 + 0.40 * oxide);
			lit = mix(lit, v2_scorch_col * 0.085, 0.86 * tear_char);
			lit *= (1.12 - 0.49 * depth) * (1.08 - 0.38 * oxide);
			if (structural) { lit *= 1.37 + 0.32 * sheen; }
		} else if (wound_v2 == 1) {
			// Meridian reflects the blue inspection light in the steel. On a
			// wreck even this bounce is diffuse only, so a dark wall stays dark.
			float bay = smoothstep(0.10, 0.38, depth) * (1.0 - smoothstep(0.54, 0.90, depth));
			lit *= mix(1.0, 0.52 + cavity_light.x, depth) * (structural ? 1.19 : 1.0);
			lit += v2_interior_accent * cavity_light.y * bay * trim_sample.r * open_f;
		} else if (wound_v2 == 5) {
			lit *= mix(1.0, 0.48, depth) * (structural ? 1.21 + sheen * 0.38 : 1.0);
		} else if (wound_v2 == 4) {
			// Issue 4048: preserve the baked crystal colour gradient in open glass cavities.
			lit = mix(lit, baked, role == 3 || role == 2 ? 0.82 : 0.62) * mix(1.0, 0.66, depth);
		}
	} else if (wound_v2 != 3 && open_f > 0.0) {
		float depth = bay_depth;
		bool hardware = section_role >= 4 || role == 2;
		vec3 stock = section_role == 5 || role == 2 ? interior_hardware[1] : interior_hardware[0];
		mat3 roles = mat3(interior_hardware[2], interior_roles[1], hardware ? stock : interior_roles[2]);
		vec3 layer = section_colour(p * 0.24, depth, hardware ? 2 : section_role, roles, interior_cut,
			interior_light_depth, interior_wall_max, section_finish);
		if (wound_v2 == 4) { layer *= section_prism(p * 0.24, depth, section_finish.y, interior_prism); }
		// Keep the role's hue and actual trim variation. The mean is a reference,
		// not the colour drawn at every point. Limit contrast so fine stock
		// variation supports the modeled ribs instead of drawing a second deck.
		vec3 mean_stock = textureLod(base_tex, UV, 14.0).rgb;
		vec3 luma = vec3(0.2126, 0.7152, 0.0722);
		float stock_value = clamp(dot(tex, luma) / max(dot(mean_stock, luma), 0.02), 0.72, 1.30);
		float relief = section_role == 0 ? 0.22 : 0.52;
		vec3 stock_tint = trusted ? base_albedo.rgb * mean_stock : layer;
		lit = mix(layer, stock_tint, relief) * mix(0.68, 1.0, section_finish.x)
			* mix(1.0, stock_value, relief);
		if (glass_reveal > 0.0 && role == 3) { lit = mix(lit, glass_pearl, 0.18 * glass_reveal); }
		lit *= mix(1.0, 1.0 - v2_wreck_soot * (1.0 - depth * 0.6), wr);
		if (wound_v2 == 0) {
			// Issue 2966 r2: deepen Sunward blast-scorch darkening toward the rupture core on non-open-bay ships
			// (Bastion V17_37 and #3156) while preserving crisp metallic rib contrast.
			float soot_n = 0.5 + 0.5 * sin(vP.x * 5.7 + sin(vP.y * 8.3 + vP.z * 6.1) * 1.4) * sin(vP.z * 7.1 - vP.y * 4.9);
			float w_now = clamp(fx_wreck, 0.0, 1.0);
			tear_char = (1.0 - smoothstep(0.0, 0.38 + 0.16 * soot_n, depth)) * (0.46 + 0.44 * soot_n) * w_now;
			lit = mix(lit, v2_scorch_col * 0.20, tear_char * 0.72);
			if (section_role == 2) { lit *= mix(1.22, 0.92, tear_char); }
			else if (section_role == 4) { lit *= mix(1.12, 0.88, tear_char); }
		}
		ao *= section_finish.x;
	}
	bool glass_frame = structural && role != 3;
	if (wound_v2 == 4 && open_f > 0.0) {
		// Issue 4048: warm gilt-to-silver grazing catch on structural frames, luminous pearl along glass struts.
		vec3 edge = glass_frame ? mix(interior_roles[2], interior_cut[0], sheen) : interior_cut[1];
		float tint = glass_frame ? 0.43 : (section_role == 2 ? 0.32 : 0.0);
		lit = mix(lit, edge * trim_sample.r * (1.0 - 0.36 * bay_depth), tint);
		lit += edge * sheen * trim_sample.r * (role == 3 ? 0.06 : 0.025);   // R3 (Order 18B): a soft grazing catch, not a lift
	}
	if (bone) {
		// Calcified sockets occlude the key, while exposed arches catch it.
		float socket = (1.0 - trim_sample.r) * (0.55 + 0.45 * bay_depth);
		ao *= 1.0 - 0.60 * socket;
		lit *= (1.0 - 0.50 * socket) * (1.0 + 0.22 * sheen * trim_sample.r);
	}
	// an older surface never shows its diagram colour, even away from a mouth: it fades toward a darker faction tone
	// (Antigravity audit on PR 1755, finding 1); a role-table surface keeps its own colour there
	if (chitin) { ALBEDO = lit; }
	else { ALBEDO = mix(trusted ? baked : lit * 0.15, lit, open_f); }
	// R555: the interior wall guide (0.11 linear mean; Glasswrights 0.45) and the 0.25 soft-glow guide are sheet warnings judged by eye, never a clamp; a brighter pick shows as picked.
	// v2_wall_max stays as that guide: with v2_wall_debug on, a wall over it is tinted magenta for a look sheet only.
	if (v2_wall_debug && (role == 0 || role == 2 || role == 4 || glass_reveal > 0.0)) {
		float lm = (ALBEDO.r + ALBEDO.g + ALBEDO.b) / 3.0;
		if (lm > v2_wall_max) { ALBEDO = mix(ALBEDO, vec3(1.0, 0.0, 1.0), 0.6); }
	}
	bool exposed_stock = wound_v2 != 3 && open_f > 0.0;
	float trim_weight = exposed_stock && !stock_trim && section_role == 0 ? 0.55 : 1.0;
	vec3 orm = mix(vec3(1.0, base_rough, base_metal), trim_sample, trim_weight);
	vec3 in_dn = fwidth(NORMAL);
	float variance = min(2.0 * dot(in_dn, in_dn), 0.28);
	// Keep even the exposed muscle satin. The light must not turn a torn lip into a mirror.
	if (chitin) {
		float dry = max(fx_wreck > 0.0 ? 0.70 : 0.48, has_orm ? orm.g : 0.66);
		ROUGHNESS = sqrt(min(dry * dry + variance, 1.0));
		METALLIC = 0.0;
		SPECULAR = (0.18 + 0.24 * sheen * orm.r) * ao;
	} else if (dressed) {
		ROUGHNESS = max(0.56, mix(mix(0.74, 0.60, wet_layer), orm.g, has_orm ? 0.20 : 0.0));
		METALLIC = 0.0;
		SPECULAR = mix(0.14, 0.19, wet_layer) * ao;
	} else if (organic && (role == 4 || wr > 0.0)) {
		float wet = smoothstep(0.26, 0.74, grain);
		ROUGHNESS = mix(0.63, 0.28, wet);
		METALLIC = 0.0;
		SPECULAR = mix(0.16, 0.36, wet) * ao;
	} else if (wound_v2 == 3) {
		ROUGHNESS = role == 1 ? 0.88 : 0.78;
		METALLIC = 0.0;
		SPECULAR = (role == 1 ? 0.04 : 0.12) * ao;
	} else if (wound_v2 == 4) {
		// Issue 4048: vitreous glossy glass/crystal (0.12 to 0.22) and polished metallic gilt structural frames.
		float polish = glass_frame ? 0.26 : (role == 3 || role == 2 ? 0.12 : 0.20);
		float finish = mix(polish, orm.g, has_orm ? 0.24 : 0.0);
		ROUGHNESS = mix(base_rough, sqrt(min(1.0, finish * finish + variance)), open_f);
		METALLIC = mix(base_metal, glass_frame ? 0.48 : 0.0, open_f);
		SPECULAR = (role == 3 ? (0.62 + 0.20 * sheen * open_f) : (0.50 + 0.16 * sheen * open_f)) * ao;
	} else if (stock_trim) {
		if (wound_v2 == 0) {
			float in_rough = structural ? clamp(orm.g * 0.82, 0.38, 0.72) : max(orm.g, 0.60);
			in_rough = mix(in_rough, 0.88, max(wr_eff * v2_wreck_soot * 0.55, tear_char * 0.72));
			ROUGHNESS = sqrt(clamp(in_rough * in_rough + variance, 0.0, 1.0));
			float base_m = max(orm.b, section_role == 2 ? 0.68 : 0.52);
			METALLIC = clamp(base_m * (1.0 - 0.50 * tear_char) * (1.0 - 0.22 * wr_eff * v2_wreck_soot), 0.14, 0.88);
			SPECULAR = mix(section_role == 2 ? 0.52 : 0.38, 0.14, tear_char) * ao;
		} else {
			float floor_rough = wound_v2 == 2 ? 0.42 : (wound_v2 == 1 ? 0.32 : 0.26);
			float finish = structural ? max(floor_rough, orm.g * 0.81) : max(floor_rough + 0.16, orm.g);
			finish = mix(finish, 0.94, tear_char);
			METALLIC = (structural ? max(orm.b, 0.53) : orm.b) * (1.0 - 0.68 * tear_char);
			SPECULAR = mix(structural ? 0.54 : 0.32, 0.12, tear_char) * ao;
			ROUGHNESS = sqrt(min(1.0, finish * finish + variance));
		}
	} else {
		float rough = clamp(v2_rough + r.w, 0.04, 1.0);
		if (has_orm) { rough = mix(rough, orm.g, 0.5); }
		if (role == 1) { rough = 0.55; }
		if (wound_v2 <= 2) { rough = mix(rough, 0.92, wr * v2_wreck_soot); }
		rough = mix(rough * 0.75, min(1.0, rough * 1.22), section_finish.y);
		if (wound_v2 == 0) {
			if (section_role == 2) { rough = min(rough, 0.58); }
			rough = mix(rough, 0.90, tear_char * 0.72);
		}
		ROUGHNESS = mix(base_rough, rough, open_f);
		float metal = (role == 1 || role == 4) ? 0.0 : ((wound_v2 <= 2 || wound_v2 == 5) ? 0.45 : 0.0);
		if (has_orm) { metal = mix(metal, orm.b, 0.5); }
		if (wound_v2 == 0) {
			if (section_role == 2) { metal = max(metal, 0.62); }
			metal *= 1.0 - 0.45 * tear_char;
		}
		METALLIC = mix(base_metal, metal, open_f);
		float spec_base = mix(0.5, 0.26, wound_v2 == 1 ? wr : 0.0);
		if (wound_v2 == 0) { spec_base = mix(section_role == 2 ? 0.54 : spec_base, 0.14, tear_char); }
		SPECULAR = spec_base * ao;
	}
	AO = ao * (has_orm ? orm.r : 1.0);
	AO_LIGHT_AFFECT = (stock_trim && wound_v2 == 0) ? 0.72 : 0.6;
	// Authored tangent-space relief stays in the wound and wreck. Do not project fake seams on new faces.
	if (has_normal) {
		NORMAL_MAP = texture(base_normal, UV).rgb;
		if (exposed_stock) { NORMAL_MAP_DEPTH = trim_weight; }
	}
	float bump = (wound_v2 == 1 || wound_v2 == 3) ? mix(0.32, 0.10, wr) : 0.6;
	float hgt = -r.y * bump;
	vec3 sx = dFdx(VERTEX);
	vec3 sy = dFdy(VERTEX);
	vec3 r1 = cross(sy, NORMAL);
	vec3 r2 = cross(NORMAL, sx);
	float det = dot(sx, r1);
	vec3 grad = sign(det) * (dFdx(hgt) * r1 + dFdy(hgt) * r2);
	vec3 bn = abs(det) * NORMAL - grad * 1.5;
	bn = dot(bn, bn) > 1e-12 ? normalize(bn) : NORMAL;   // a grazing face (det 0) keeps its normal, never NaN (audit finding 2)
	NORMAL = normalize(mix(NORMAL, bn, open_f * (trusted ? 0.4 : 0.8)));
	float pulse = 0.75 + 0.25 * sin(scene_t * (wound_v2 == 3 ? 2.3 : 1.1) + vP.x * 0.4);
	float fade = wound_v2 == 4 ? mix(1.0, 0.25, wr) : (1.0 - wr * 0.85);
	float pw = clamp(fx_power, 0.0, 1.0);
	vec3 em = v2_interior_accent * r.z * pulse * fade * open_f * 0.35 * pw;
	if (!stock_trim) { em += v2_interior_accent * near * 0.04 * (1.0 - wr); }
	em += glass_pearl * 0.08 * glass_reveal;
	if (wound_v2 == 4 && open_f > 0.0) {
		// Issue 4048: exposed glass ribs and gilt optical frames catch a soft pearl-to-prism Fresnel rim, so an open room
		// reads as the ship's own glasswork, not flat slate. Grazing view only, faint, and dimmed on a wreck.
		// R3 (Order 18B): the rim tint is the hull's dim pearl, so the opening never glows brighter than the ship.
		float gfres = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 4.0);
		vec3 gprism = 0.5 + 0.5 * cos(6.2831853 * (vec3(0.0, 0.33, 0.67) + gfres * 1.1 + r.x * 0.3));
		em += mix(vec3(0.32, 0.35, 0.34), gprism, 0.4) * gfres * 0.02 * open_f * (1.0 - wr * 0.6);
	}
	// The small physical core can retain light. Do not emit from the whole housing or wall.
	if (wound_v2 == 4 && role == 2 && wr > 0.0) {
		vec3 core_tex = base_emission.rgb * base_emission_energy * texture(base_em_tex, UV).rgb;
		float core_mask = clamp(max(core_tex.r, max(core_tex.g, core_tex.b)), 0.0, 1.0);
		em += section_light(interior_light, section_finish.z * core_mask, 0.14 * open_f);
	}
	// Cut full-face Directorate emission on the first wreck frame. A 0.8 s fade could still light the entire box.
	// Kill procedural light too. Only the mapped service lens retains steady emergency power.
	bool directorate_wreck = wound_v2 == 1 && fx_wreck > 0.0;
	if (directorate_wreck) { em = vec3(0.0); }
	float lens = 0.0;   // issue 2966 r10b: how much of this texel is a lamp lens (open-bay kit only)
	vec3 bem = vec3(0.0);
	if (!directorate_wreck) {
		// H3: legacy surfaces keep only authored brightness, in faction colour. Role-table colour is already correct.
		vec3 bsrc = base_emission.rgb * base_emission_energy * texture(base_em_tex, UV).rgb;
		float bl = max(bsrc.r, max(bsrc.g, bsrc.b));
		float am = max(v2_interior_accent.r, max(v2_interior_accent.g, v2_interior_accent.b));
		// Issue 2966 r6: only an open-bay lens or core (fixture_floor > 0) keeps a faint glow once the wreck is dark.
		float keep = max(pw * (1.0 - wr), fixture_floor);
		bem = (trusted ? bsrc : v2_interior_accent / max(am, 1e-3) * bl) * keep * mix(0.15, 1.0, open_f);
		// Issue 2966 r10b: a lamp lens (open-bay kit, role wall, its own emission map) joins the HDR band. Its diffuser
		// takes little of the key (the map's lit texels only, so the bezel round it is unchanged), so it reads as a light,
		// not as lit tan plastic.
		if (role == 0 && fixture_floor > 0.0 && lamp_hdr > 1.5) {
			lens = clamp(max(texture(base_em_tex, UV).r, max(texture(base_em_tex, UV).g, texture(base_em_tex, UV).b)) * 1.5, 0.0, 1.0);
			// Issue 2966 r11 (Neon look r10: two 255-white blooms in the live breach cavity, a headlight at cam 60): on a
			// powered live hull keep was 1, so the lens burned at 6x its map, 1.4x the wreck lamp Neon passed, and AgX
			// and glow turned it white. A lens holds the passed wreck level (floor x lamp_hdr) whatever the power.
			bem *= lamp_hdr * fixture_floor / max(keep, 1e-3) * mix(vec3(1.0), LAMP_DEEPEN, lens);   // deeper orange, so AgX keeps it amber
			ALBEDO *= mix(1.0, 0.1, lens);
		}
	} else if (fixture_floor > 0.0 && role == 0 && trusted) {
		bem = base_emission.rgb * base_emission_energy * texture(base_em_tex, UV).rgb * fixture_floor;
	}
	bool hdr_core = (role == 2 || lens > 0.0) && !directorate_wreck;
	// A core is the HDR band, and so is a lamp lens (issue 2966 r10b); both stay apart from the soft light below.
	// Issue 2966 r9/r2: broken-open Sunward cavities are occluded from the direct sun by the surrounding hull armor, so
	// the dark-iron shadow fill and localized warm internal amber bounce fold into soft, never into the HDR band.
	vec3 soft = em + (hdr_core ? vec3(0.0) : bem);
	if (fx_wreck > 0.0 && wound_v2 == 0) {
		float w_clamp = clamp(fx_wreck, 0.0, 1.0);
		float rib_boost = section_role == 2 ? 1.32 : (section_role == 4 ? 1.16 : 1.0);
		float ember_band = 1.0 - smoothstep(0.12, 0.88, bay_depth);
		float steel_ao = AO * AO;
		if (stock_trim) {
			vec3 shadow_fill = ALBEDO * AO * WRECK_SHADOW_FILL * (1.0 - tear_char * 0.45) * rib_boost;
			vec3 warm_bounce = v2_interior_accent * (0.002 + 0.005 * ember_band) * steel_ao * (1.0 - tear_char * 0.55) * rib_boost;
			soft += min(shadow_fill + warm_bounce, vec3(0.065)) * w_clamp;
		} else if (open_f > 0.0) {
			vec3 warm_cavity = (ALBEDO * AO * 0.22 + v2_interior_accent * (0.001 + 0.003 * ember_band) * steel_ao) * (1.0 - tear_char * 0.55) * rib_boost;
			soft += min(warm_cavity, vec3(0.048)) * w_clamp * open_f;
		}
	}
	// Only authored open bays receive the extra reflected light. Meridian open
	// bays fold restrained cavity shadow fill and cool steel bounce into soft
	// light so recessed rooms read clearly in shadow while bulkhead emission
	// stays suppressed by directorate_wreck above (issue 4103).
	if (stock_trim && open_f > 0.0 && (wound_v2 == 1 || wound_v2 == 2 || wound_v2 == 4 || wound_v2 == 5)) {
		float falloff = 1.0 - smoothstep(0.08, 0.93, bay_depth);
		vec3 fill = ALBEDO * cavity_light.x * AO;
		float bounce = cavity_light.y * AO * AO;
		if (wound_v2 == 1) {
			fill *= structural ? 1.18 : 1.0;
			bounce *= falloff * (structural ? 1.28 : 0.78);
		} else if (wound_v2 == 2) {
			bounce *= falloff * (1.0 - 0.72 * tear_char) * (structural ? 1.30 : 0.85);
			fill *= 1.0 - 0.62 * tear_char;
		} else if (wound_v2 == 5) {
			bounce *= (0.18 + 0.82 * sheen) * falloff * (structural ? 1.45 : 0.72);
		} else {
			bounce *= (0.28 + sheen) * (0.38 + 0.62 * falloff);
		}
		soft += (fill + v2_interior_accent * bounce) * open_f;
	}
	// R555: the interior wall guide (0.11 linear mean; Glasswrights 0.45) and the 0.25 soft-glow guide are sheet warnings judged by eye, never a clamp; a brighter pick shows as picked.
	EMISSION = (bone || (organic && (role == 4 || fx_wreck > 0.0))) ? vec3(0.0) : soft + (hdr_core ? bem : vec3(0.0));
}
"""


# Issue 2966 r7 (Neon look r6, FIX FIRST 3; Artoo on PR 3028: wreck rooms only): rooms draw both sides, and a deck's
# underside or a wall's back can sit in the same plane as the next part's lit face (wreck_overlap_probe: opposite-facing
# pairs under 1 mm apart). On a wreck the back face lost its light and won the depth tie on whole triangles (black bands
# across a grey plate). In this wreck variant it sits a hair behind (reversed Z: a smaller depth is farther), so the lit
# face always wins. A mirrored ship flips sides. Live breach rooms use INTERIOR and keep early depth.
# fx_hull.gd interior_material_v2 swaps this mark in INTERIOR for the depth line on a wreck room.
const WRECK_BACK_MARK := "\t// WRECK_BACK_DEPTH (INTERIOR_WRECK only; live rooms keep early depth)\n"
const WRECK_BACK_LINES := "\tbool depth_back = FRONT_FACING == (determinant(mat3(MODEL_MATRIX)) < 0.0);\n\tDEPTH = FRAGCOORD.z * (depth_back ? " + BACK_FACE_DEPTH + " : 1.0);\n"

# Issue 462, the tell: a tear along one or two break lines (a capital has two), drawn as an overlay on the dying hull. It
# grows across the hull from the hit side (grow, half_span: -1 at the hit side, +1 across), white-hot at its moving tip
# and ember behind, at least two pixels wide at any camera. straight = 1 for a lance cut (the beam's own line).
# R398 (issue 1394, Ryan Nov 21: "The whole hull shouldn't glow green either. Just specific affected areas"): an acid
# kill's tell. Up to six spots in the ship's frame (xyz, radius), each a sick green patch with a ragged, eaten edge that
# spreads from a third of its radius to all of it between rise.x and rise.y (scene_t). No line, no white.
# Wave 0 (Fable and Astra, Nov 23): the old patch faded out over two thirds of its radius and read as the banned soft
# green bloom. Now it is etched into the plating: a hard eaten edge about a pixel wide at any camera, a thin bright
# rim where the acid is still eating, and a dim pitted floor inside. Nothing glows past the edge.
const MELT_GLOW := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform mat4 frame;
uniform vec4 spots[6];
uniform int n_spots = 0;
uniform vec2 rise = vec2(0.0, 1.0);
uniform vec3 hot = vec3(0.62, 0.85, 0.18);
uniform vec3 deep = vec3(0.26, 0.40, 0.05);
varying vec3 hp;
void vertex() {
	hp = (frame * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float u = clamp((scene_t - rise.x) / max(rise.y - rise.x, 0.0001), 0.0, 1.0);
	float rim = 0.0;
	float floor_g = 0.0;
	for (int i = 0; i < 6; i++) {
		if (i >= n_spots) { break; }
		float rad = max(spots[i].w, 0.001);
		float r = rad * (0.35 + 0.65 * u);
		vec3 q = (hp - spots[i].xyz) / rad;
		// two octaves: big bites and small teeth, so the edge is eaten, not a round blob
		float eaten = (vnoise(q.xy * 3.1 + q.z * 1.7 + float(i) * 4.3) - 0.5) * 0.45
			+ (vnoise(q.xy * 11.0 - q.z * 6.0 + float(i) * 9.1) - 0.5) * 0.18;
		float d = distance(hp, spots[i].xyz) / r + eaten;
		float aa = clamp(fwidth(d), 0.002, 0.15);   // capped: edge-on faces and silhouettes must not smear the edge (audit)
		float inside = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, d);
		// the rim: a thin band just inside the edge, about two pixels or 6% of the radius, whichever is wider
		float band = max(0.06, aa * 2.0);
		rim = max(rim, inside * smoothstep(1.0 - band * 2.0, 1.0 - band * 0.5, d));
		// the floor: pitted plating, dim, specks of live acid in the pits
		float pit = smoothstep(0.58, 0.72, vnoise(hp.xy * 2.3 / rad * 4.0 + hp.z * 3.0 + float(i) * 2.0));
		floor_g = max(floor_g, inside * (0.30 + 0.55 * pit));
	}
	float pulse = 0.90 + 0.10 * sin(scene_t * 4.5 + hp.x * 0.7);
	// kept under the cine look's glow threshold (0.8, look.gd) even over lit plating, so the rim never blooms (audit)
	vec3 col = max(deep * floor_g, hot * rim * 0.62);
	ALBEDO = clamp(col * u * pulse * 1.5 * fx_gain, 0.0, 8.0);
}
"""


const TEAR := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform bool molten = false;
uniform bool edge_strip = false;
uniform vec3 centre = vec3(0.0);
uniform float lift = 0.0;
uniform float lift_px = 0.35;
uniform mat4 frame;
uniform vec2 open_a = vec2(0.3, 1.33);
uniform vec3 cut_at = vec3(0.0);
uniform vec3 cut_axis = vec3(1.0, 0.0, 0.0);
uniform vec2 open_b = vec2(-1.0, 1.0);
uniform vec3 cut_at_b = vec3(0.0);
uniform vec3 cut_axis_b = vec3(1.0, 0.0, 0.0);
uniform vec3 grow = vec3(0.0, 0.0, -1.0);
uniform float half_span = 1.0;
uniform float tear_gain = 1.0;
uniform float width = 0.1;
uniform vec3 tip = vec3(1.0, 0.94, 0.82);
uniform vec3 ember = vec3(1.0, 0.36, 0.07);
uniform vec3 tip_col = vec3(1.0);
uniform vec3 pigment = vec3(1.0);
// Issue 3887 (RULEBOOK 6.9a): the line's body is the authored torn-seam mask (assets/fx/torn_seam: red the hot core and
// shard edges, alpha the heat halo), bound by fx.mat. Code only places it along the cut and runs its heat.
uniform sampler2D seam_art : hint_default_transparent, filter_linear_mipmap, repeat_enable;
varying vec3 cut_p;
varying float view_d;
// Both passes sample the same point on the mask when the exact cut replaces the plan.
float seam_u(vec3 point) {
	return clamp(0.5 + dot(point - centre, grow) / (2.0 * max(half_span, 0.001)), 0.0, 1.0) * 6.0;
}
void vertex() {
	cut_p = (frame * vec4(VERTEX, 1.0)).xyz;
	view_d = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	if (edge_strip) {
		// PILOT.seam_arrays supplies the welded points and edge tangent. Expand only the width in view space.
		vec2 tangent = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xy;
		vec2 dir = tangent / max(length(tangent), 0.00001);
		float pixel = px_world(1.0, max(view_d, 0.01), PROJECTION_MATRIX);
		vec2 offset = pixel * (vec2(-dir.y, dir.x) * UV.y * 1.65 + dir * UV.x * 0.55);
		UV = vec2(seam_u(VERTEX), 0.5 + UV.y * 0.5);
		VERTEX += inverse(mat3(MODELVIEW_MATRIX)) * vec3(offset, min(pixel * lift_px, lift));
	}
}
vec3 molten_seam(vec2 uv, vec2 span) {
	// Six repeats can select a single-row mip at battle distance. Mip 2 keeps the hot centre and clear edges.
	vec4 art = textureLod(seam_art, uv, 2.0);
	float heat = smoothstep(span.x, max(span.y, span.x + 0.001), scene_t);
	float pulse = 1.0 + 0.035 * (1.0 - fx_calm) * sin(scene_t * 14.0);
	float core = art.r * art.a;
	vec3 rim = edge_strip ? pigment : ember;
	vec3 peak = edge_strip ? tip_col : tip;
	// Only Sunward warms from orange. Blue arcs and violet tears stay in their own hue even at low heat.
	vec3 cool = rim * 0.35;
	if (molten) { cool = rim * vec3(0.8, 0.35, 0.12); }
	vec3 metal = mix(cool, rim, heat);
	return mix(metal, peak * 1.65, core * heat) * (0.35 + core) * art.a * pulse * heat * mix(1.0, 0.60, fx_calm);
}
vec3 tear_line(vec3 at, vec3 axis, vec2 open, float pxw) {
	if (scene_t <= open.x) { return vec3(0.0); }
	float w = max(width, pxw * 3.2);
	float across = dot(cut_p - at, axis) / (w * 8.0);
	if (abs(across) >= 0.5) { return vec3(0.0); }
	vec2 uv = vec2(seam_u(cut_p), 0.5 + across);
	return molten_seam(uv, open);
}
void fragment() {
	float pxw = px_world(1.0, view_d, PROJECTION_MATRIX);
	vec3 col = edge_strip ? molten_seam(UV, open_a) : tear_line(cut_at, cut_axis, open_a, pxw);
	if (!edge_strip && open_b.x >= 0.0) { col += tear_line(cut_at_b, cut_axis_b, open_b, pxw); }
	col *= tear_gain;
	if (dot(col, col) < 1e-6) { discard; }
	ALBEDO = clamp(col * fx_gain, 0.0, 8.0);
}
"""

# Issue 1077: a ragged, stepped offset along a cut's axis, so a tear line wanders across the plates: value noise over the
# cut plane in plate-sized cells, eased so each plate holds a level and the line steps between them, plus a finer octave.
# fx_jag.x is the reach (ship units), fx_jag.y the plate size; zero reach is a straight line.
const JAG_FN := """
uniform vec2 fx_jag = vec2(0.0, 1.0);
float fxj_hash(vec3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
float fxj_vn(vec3 x) {
	vec3 i = floor(x);
	vec3 f = smoothstep(0.3, 0.7, fract(x));
	return mix(mix(mix(fxj_hash(i), fxj_hash(i + vec3(1.0, 0.0, 0.0)), f.x), mix(fxj_hash(i + vec3(0.0, 1.0, 0.0)), fxj_hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(fxj_hash(i + vec3(0.0, 0.0, 1.0)), fxj_hash(i + vec3(1.0, 0.0, 1.0)), f.x), mix(fxj_hash(i + vec3(0.0, 1.0, 1.0)), fxj_hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}
float fx_jag_offset(vec3 p, vec3 axis) {
	if (fx_jag.x <= 0.0) { return 0.0; }
	vec3 q = (p - axis * dot(p, axis)) / max(fx_jag.y, 1e-4);
	float v = 0.7 * fxj_vn(q) + 0.3 * fxj_vn(q * 2.7 + 5.3);
	return (v - 0.5) * 2.0 * fx_jag.x;
}
"""

# Issue 1077 (prototype, off by default: rendering/effects/death_story): structural strain before a big hull splits. The
# plating along each break line bulges a little and ripples (outward only, so it never sinks into the authored decks),
# and the dying hull's power-down material and the tear overlay move it the same way. Ship-space points and normals.
const STRAIN_FN := """
uniform vec4 fx_strain_at[3];
uniform vec4 fx_strain_n[3];
uniform vec3 fx_strain_k = vec3(0.0, 1.0, 0.0);
uniform vec2 fx_strain_t = vec2(1e9, 1e9);
float fx_strain_amount(float t) { return smoothstep(fx_strain_t.x, fx_strain_t.y, t); }
float fx_strain_band(int i, vec3 p) {
	if (fx_strain_at[i].w <= 0.0) { return 0.0; }
	float d = dot(p - fx_strain_at[i].xyz, fx_strain_n[i].xyz);
	float e = 1.0 - smoothstep(0.0, max(fx_strain_n[i].w, 0.0001), abs(d));
	return e * e;
}
vec3 fx_strain_offset(vec3 p, vec3 n, float t) {
	float a = fx_strain_amount(t) * fx_strain_k.x;
	if (a <= 0.0) { return vec3(0.0); }
	float f = max(fx_strain_band(0, p), max(fx_strain_band(1, p), fx_strain_band(2, p)));
	if (f <= 0.0) { return vec3(0.0); }
	float w = fx_strain_k.y;
	float rip = sin(dot(p, vec3(1.0, 0.37, 0.71)) * w) * sin(dot(p, vec3(-0.43, 1.0, 0.29)) * w * 1.37);
	return n * a * f * (0.35 + 0.65 * rip * rip);
}
"""


# Issue 1077: the tear overlay for the strain prototype. The same tear, on plating moved exactly as the power-down
# material moves it (plus a hair outward, so the additive overlay never loses its depth test), and hairline stress
# cracks along every break line, broken into dashes and flickering, that appear while the hull strains.
static func tear_strain_code() -> String:
	var c := patch(TEAR, "uniform mat4 frame;", "uniform mat4 frame;\n" + STRAIN_FN + "uniform vec3 fx_hair = vec3(0.02, 1.0, 0.0);\n" + JAG_FN)
	# Issue 3887 (RULEBOOK 6.9a): the hairlines are the authored stress-crack mask (assets/fx/stress_hairline), its own
	# broken runs and side cracks in place of a code-drawn line cut into dashes
	c = patch(c, "uniform vec3 fx_hair = vec3(0.02, 1.0, 0.0);", "uniform vec3 fx_hair = vec3(0.02, 1.0, 0.0);\nuniform sampler2D hair_art : hint_default_transparent, filter_linear_mipmap, repeat_enable;")
	c = patch(c, "\tcut_p = (frame * vec4(VERTEX, 1.0)).xyz;\n",
		"\tcut_p = (frame * vec4(VERTEX, 1.0)).xyz;\n\tvec3 sn = normalize(mat3(frame) * NORMAL);\n\tvec3 so = fx_strain_offset(cut_p, sn, scene_t);\n\tVERTEX += inverse(mat3(frame)) * (so * 1.08 + sn * fx_strain_k.x * 0.04 * fx_strain_amount(scene_t));\n")
	c = patch(c, "\tif (dot(col, col) < 1e-6) { discard; }",
		"""\tfloat amt = fx_strain_amount(scene_t);
	if (amt > 0.0 && !molten && tear_gain > 0.0 && fx_strain_k.x > 0.0) {
		float hw = max(fx_hair.x, pxw * 1.3);
		for (int i = 0; i < 3; i++) {
			if (fx_strain_at[i].w <= 0.0) { continue; }
			vec3 axis = fx_strain_n[i].xyz;
			float side = dot(cut_p - fx_strain_at[i].xyz, axis);
			if (abs(side) >= 4.0 * max(width, pxw * 3.2)) { continue; }
			float wig = sin(dot(cut_p, vec3(2.3, 9.1, 4.7))) * 0.6 + sin(dot(cut_p, vec3(6.1, 3.7, 12.9))) * 0.4;
			float jag = fx_jag_offset(cut_p, axis);
			float hd = side + wig * hw * 1.2 + jag;
			vec3 run = snorm(cross(axis, abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
			// the crack runs tile about every nine old dashes along the break; the mask spans 14 hairline widths across
			vec4 hair = texture(hair_art, vec2(dot(cut_p, run) * fx_hair.y / 5.7 + float(i) * 0.37, clamp(0.5 + hd / (hw * 28.0), 0.0, 1.0)));
			float line = hair.r * hair.a;
			// Pulse a whole fracture together so a bright spot cannot travel across the plate.
			float flick = 0.65 + 0.035 * (1.0 - fx_calm) * sin(scene_t * 14.0 + float(i) * 2.1);
			col += ember * fx_hair.z * line * flick * amt;
			// far away the band itself carries the tell (the hairlines are under a pixel at the battle camera): it brightens as a
			// pixel grows towards a tenth of the band's half width
			float far = clamp(pxw / max(fx_strain_n[i].w * 0.1, 1e-4), 0.0, 1.0);
			col += ember * (0.12 + 0.33 * far) * 0.45 * flick * fx_strain_band(i, cut_p + axis * jag) * amt;
		}
	}
	if (dot(col, col) < 1e-6) { discard; }""")
	return c


# Screen-space distortion: shockwave rings and heat haze bend the picture behind them (max only).
# Per quad: a0 = (pos, tStart), a1 = (normal, life), a3 = (size0, size1, kind, strength). See DistortKind in fx.gd.
const DISTORT_BEAM := 2
const DISTORT := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D w2_flow : filter_linear, repeat_enable;
uniform float beam_still = 0.0;
varying vec2 vUv;
varying vec4 vInfo;
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	float age = pAge(a, a4.x);
	float life = a1.w;
	vUv = vec2(0.0); vInfo = vec4(0.0);
	bool quiet_beam = a4.y > 0.0 && (beam_still > 0.5 || fx_calm > 0.5);
	if (a < 0.0 || age >= life || quiet_beam) {
		""" + HIDE + """
	} else {
		float t = age / life;
		float size = mix(a3.x, a3.y, 1.0 - spow(1.0 - t, 2.5));
		vec3 c = (MODEL_MATRIX * vec4(a0.xyz, 1.0)).xyz;
		float beam_ribbon = step(1.5, a3.z);
		if (beam_ribbon > 0.5) {
			// Issue 3130: align distortion quad along beam axis (a1.xyz) as a heat-shimmer ribbon, not a tiny circle
			vec3 wdir = snorm((MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz);
			vec3 side = snorm(cross(wdir, CAMERA_POSITION_WORLD - c));
			vec3 wp = c + wdir * (VERTEX.x * size) + side * (VERTEX.y * size * 0.28);
			POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
		} else {
			vec4 vp = VIEW_MATRIX * vec4(c, 1.0);
			vp.xy += VERTEX.xy * size;
			POSITION = PROJECTION_MATRIX * vp;
		}
		vUv = VERTEX.xy * 2.0;
		vInfo = vec4(t, a3.z, a3.w, age);
	}
}
void fragment() {
	vec2 p = vUv;
	float beam_ribbon = step(1.5, vInfo.y);
	float r = mix(length(p), length(vec2(p.x * 0.88, p.y)), beam_ribbon);
	if (r > 1.0) { discard; }
	float t = vInfo.x; int k = int(vInfo.y + 0.5); float S = vInfo.z;
	if (k == 2 && fx_calm > 0.5) { discard; }
	vec2 off = vec2(0.0);
	float shimmer_gate = 1.0;
	if (k == 0) {
		float d = (r - 0.8) / 0.12;
		float plen = length(p);
		vec2 pdir = plen > 1e-5 ? p / plen : vec2(0.0);
		off = pdir * exp(-d * d) * S * 0.03 * (1.0 - t);
	} else {
		vec4 wf = texture(w2_flow, vec2(p.x * mix(1.4, 2.8, beam_ribbon) - scene_t * 3.2, p.y * 1.4 + scene_t * 0.9));
		float wf_gate = clamp(max(wf.b, wf.g) * 2.0, 0.0, 1.0);
		float n1 = (wf.b - 0.5) * wf_gate;
		float n2 = (wf.g - 0.5) * wf_gate;
		float env = sin(3.14159 * t) * mix(1.0, 1.0 - fx_calm, 1.0 - beam_ribbon);
		off = vec2(n1, n2) * S * mix(0.014, 0.024, beam_ribbon) * (1.0 - r) * env;
		shimmer_gate = wf_gate;
	}
	ALBEDO = textureLod(screen_tex, SCREEN_UV + off, 0.0).rgb;
	ALPHA = clamp((1.0 - r) * mix(4.0, 3.2, beam_ribbon) * shimmer_gate * mix(1.0, 0.0, fx_calm * step(0.5, vInfo.y)), 0.0, 1.0);
}
"""


# Eclipse weapons, issue 815. Separate alpha materials keep the violet-black
# occluding sheath local to Doom; all other beam kinds retain their shaders.
const ECLIPSE_ARC := """
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform float gate = 1.0;
uniform vec3 eclipse_sheath;
uniform sampler2D kit_flow : filter_linear, repeat_enable;
varying vec4 vCol;
varying vec4 vArc;
varying float vWidth;
varying float vSeed;
varying float vLen;
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float age = scene_t - a4.x;
	vCol = vec4(0.0); vArc = vec4(0.0); vWidth = 1.0; vSeed = a3.z; vLen = max(a1.w, 0.5);
	if (age < 0.0 || age >= a4.y || gate <= 0.001) {
		""" + HIDE + """
	} else {
		float s = VERTEX.x;
		vec3 dir = snorm(a1.xyz);
		vec3 n1 = snorm(cross(dir, abs(dir.y) < 0.9 ? vec3(0,1,0) : vec3(1,0,0)));
		vec3 n2 = cross(n1, dir);
		float flow_t = age * mix(1.0, 0.35, fx_calm);
		// Held aim, with small eddies carried down the discharge channel.
		float jag = (vnoise(vec2(s * 15.0, a3.z * 7.0)) - 0.5) * 1.4;
		jag += (vnoise(vec2(s * 45.0 - flow_t * 6.0, a3.z * 13.0)) - 0.5) * 0.35;
		vec3 p = a0.xyz + dir * s * a1.w;
		p += (n1 * jag + n2 * sin(s * 21.0 - flow_t * 3.0 + a3.z) * 0.24) * sin(s * 3.141593) * a1.w * 0.022;
		vec3 wp = (MODEL_MATRIX * vec4(p, 1.0)).xyz;
		vec3 wd = snorm((MODEL_MATRIX * vec4(dir, 0.0)).xyz);
		vec3 side = snorm(cross(wd, CAMERA_POSITION_WORLD - wp));
		float du = frame_world(1.0, max(-(VIEW_MATRIX * vec4(wp,1)).z, 0.01), PROJECTION_MATRIX, 1080.0);
		float width = max(mix(a3.x, a3.y, s), du * 44.0);
		vWidth = width / du;
		wp += side * VERTEX.y * width;
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(wp, 1.0);
		vCol = vec4(a2.rgb, a2.a * gate);
		vArc = vec4(s, VERTEX.y * 2.0, age, a4.y);
	}
}
void fragment() {
	float s = vArc.x; float age = vArc.z; float life = vArc.w;
	float y = vArc.y * vWidth * 0.5;
	float t = age * mix(1.0, 0.35, fx_calm);
	float advect = s * 32.0 - t * 8.0;
	float env = smoothstep(0.0, mix(0.035, 0.14, fx_calm), age);
	env *= 1.0 - smoothstep(max(0.0, life - 0.20), life, age);
	float edge_s = clamp(0.22 / max(vLen, 0.5), 0.001, 0.012);
	float ends = smoothstep(0.0, edge_s, s) * (1.0 - smoothstep(1.0 - edge_s, 1.0, s));
	ends *= 1.0 - smoothstep(age / 0.03 - 0.04, age / 0.03 + 0.04, s);
	// Independent scales swell, pinch and erode the edge. There is no rim line.
	float broad = vnoise(vec2(advect * 0.28, vSeed * 21.0));
	float grain = vnoise(vec2(advect * 2.3, y * 0.42 + vSeed * 9.0));
	float wisps = texture(kit_flow, vec2(s * 8.0 - t * 1.6, y * 0.035 + vSeed)).b;
	// R277: the hot braids sit inside a tighter, barrel-proportional noise-eroded violet body.
	float radius = 5.2 + broad * 6.0;
	float edge = radius - abs(y) + (grain - 0.5) * 4.5 + (wisps - 0.5) * 3.0;
	float sheath = smoothstep(-1.5, 2.5, edge) * (0.55 + grain * 0.4);
	float haze = exp(-y*y / (radius*radius*1.6)) * (0.16 + wisps * 0.10);
	float pulse = 0.65 + 0.35 * sin(s * 24.0 - t * 19.0);
	// Three slender braided filaments, with independent turbulent centres.
	float twist = s * 46.0 - t * 11.0 + vSeed * 6.0;
	float centre = (grain - 0.5) * 0.9;
	float spread = 1.2 + broad * 3.2;
	float f0 = centre + sin(twist) * spread;
	float f1 = centre + sin(twist * 1.13 + 2.094) * spread * 0.82 + (wisps - 0.5) * 1.2;
	float f2 = centre + sin(twist * 0.91 + 4.189) * spread * 1.12 - (grain - 0.5) * 1.1;
	float d0 = y - f0;
	float d1 = y - f1;
	float d2 = y - f2;
	float hot0 = exp(-((d0 / 0.80) * (d0 / 0.80)));
	float hot1 = exp(-((d1 / 0.65) * (d1 / 0.65)));
	float hot2 = exp(-((d2 / 0.72) * (d2 / 0.72)));
	float filaments = hot0 + hot1 * 0.85 + hot2 * 0.7;
	float glow = exp(-((d0 / 2.1) * (d0 / 2.1))) + exp(-((d1 / 1.7) * (d1 / 1.7))) * 0.6;
	float white = exp(-((d0 / 0.26) * (d0 / 0.26)));
	// A fork's tip expires within 3 to 5 frames. Clocks are staggered by root.
	float lane = floor(s * 13.0); float q = fract(s * 13.0);
	float beat = fract(t * 10.0 + h21(vec2(lane, vSeed)));
	float alive = smoothstep(0.0, 0.10, beat) * (1.0 - smoothstep(0.26, 0.55, beat));
	float branch = (mod(lane, 2.0) * 2.0 - 1.0) * (1.8 + sqrt(q) * 12.0);
	branch += sin(q * 27.0 + lane) * 1.5;
	float fb = (y - branch) / 0.65;
	float fork = exp(-(fb * fb)) * (1.0 - smoothstep(0.32, 0.65, q)) * alive;
	vec3 core_col = vCol.rgb;
	// The weapon_core colour (deep violet since issue 1503) stays on the hot strands; the surrounding flow is violet.
	vec3 violet = eclipse_sheath / max(max(eclipse_sheath.r, eclipse_sheath.g), max(eclipse_sheath.b, 0.0001));
	vec3 colour = eclipse_sheath * (0.45 + grain * 1.3);
	colour += violet * (sheath * (0.18 + wisps * 0.28 + grain * 0.22) + haze * 0.22);
	colour += core_col * (glow * 0.5 + filaments * (2.0 + pulse * 1.5) + fork * 2.0);
	colour += vec3(0.95, 0.90, 1.0) * white * (0.5 + pulse * 0.8);
	ALBEDO = colour * fx_gain;
	ALPHA = clamp((sheath * 0.85 + haze + filaments + fork) * env * ends * min(vCol.a, 1.0), 0.0, 0.98);
}
"""

# One ballistic head and its deposited, cooling history. a3.z is flight time.
# Positive a4.y is a tail-only packet's cooling time, with a3.w its still flow phase.
# Beam residue uses a4.w flow repeats over the complete span. The magnitude
# of a4.z splits the edges around a dark centre. Negative draws them inward.
# The R271 tracer supersedes the old two-frame/26 px rule for kind 5 only.
const NULL_SLUG := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform float gate = 1.0;
uniform sampler2D w2_flow : repeat_enable, filter_linear_mipmap;
varying vec4 vTrace;
varying vec4 vTint;
varying vec4 vShape;
varying float vPhase;
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	bool tail_only = a4.y > 0.0;
	bool spent = tail_only && a4.w > 0.0;
	float age = scene_t - a0.w;
	if (age > -0.0001) { age = max(age, 0.0); }
	vTrace = vec4(0.0); vTint = vec4(0.0); vShape = vec4(0.0); vPhase = a3.w + VERTEX.x * a4.w;
	if (age < 0.0 || age >= a1.w || gate <= 0.0 || (tail_only && (a3.x < 0.01 || (!spent && a3.z <= 0.0)))) {
		""" + HIDE + """
	} else {
		float flight = tail_only ? a3.z : max(a3.z, a4.x < 0.0 ? 0.0001 : 0.016667);
		float head_s = 1.0;
		if (!spent) { head_s = clamp(age / flight, 0.0, 1.0); }
		vec3 dir = snorm(a1.xyz);
		vec3 seg_tail = (MODEL_MATRIX * vec4(a0.xyz, 1.0)).xyz;
		vec3 head = (MODEL_MATRIX * vec4(a0.xyz + dir * a3.x * head_s, 1.0)).xyz;
		vec3 wd = snorm((MODEL_MATRIX * vec4(dir, 0.0)).xyz);
		float du_t = frame_world(1.0, max(-(VIEW_MATRIX * vec4(seg_tail, 1.0)).z, 0.01), PROJECTION_MATRIX, 1080.0);
		float du_h = frame_world(1.0, max(-(VIEW_MATRIX * vec4(head, 1.0)).z, 0.01), PROJECTION_MATRIX, 1080.0);
		// A tiny head quad exists even at t=0, rooted flush at the muzzle (per-end depth avoids muzzle bloat).
		vec3 tail = tail_only ? seg_tail : seg_tail - wd * du_t * 8.0;
		vec3 front = tail_only ? head : head + wd * du_h * 10.0;
		vec3 base_p = mix(tail, front, VERTEX.x);
		float du = mix(du_t, du_h, VERTEX.x);
		vec3 side = snorm(cross(wd, CAMERA_POSITION_WORLD - base_p));
		float width = max(a3.y, du * (tail_only ? 5.0 : 16.0));
		if (spent && a4.z < 0.0) { width *= 1.0 - 0.55 * smoothstep(0.0, a1.w, age); }
		vec3 p = base_p + side * VERTEX.y * width;
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p, 1.0);
		float along = tail_only ? VERTEX.x * head_s : mix(-du_t * 8.0, a3.x * head_s + du_h * 10.0, VERTEX.x) / max(a3.x, 0.001);
		vTrace = vec4(along, tail_only ? VERTEX.y : VERTEX.y * width / max(du, 0.00001), age, flight);
		vShape = vec4(head_s, a3.x / max(du, 0.00001), tail_only ? abs(a4.z) : -a4.x, a4.y);
		vTint = vec4(a2.rgb, a2.a * gate);
	}
}
vec4 gauss_light(float s, float y, float age, float flight, float lag) {
	float end_age = max(age - flight, 0.0);
	// Pixel-scaled muzzle anchor so gauss shots emerge strictly flush from the barrel mouth at every range.
	float muzzle_px = s * vShape.y;
	float rear = smoothstep(0.0, 5.0, muzzle_px);
	float taper = mix(0.58, 1.0, smoothstep(0.0, 16.0, muzzle_px));
	float ys = y / (1.45 * taper);
	float streak = exp(-(ys * ys)) * rear;
	float passed = 1.0 - smoothstep(vShape.x, vShape.x + 0.003, s);
	streak *= passed;
	streak *= exp(-lag * 4.8) * (1.0 - smoothstep(0.32, 0.52, end_age));
	float head_x = (vShape.x - s) * vShape.y;
	float hx = head_x / 4.5;
	float hy = y / 3.0;
	float head = exp(-(hx * hx) - (hy * hy));
	head *= vShape.z > 0.0 ? (scene_t < vShape.z ? 1.0 : 0.0) : 1.0 - smoothstep(flight, flight + 0.018, age);
	float yw = y / 3.4;
	float wake = exp(-(yw * yw)) * rear * exp(-lag * 3.0) * passed;
	wake *= 1.0 - smoothstep(0.45, 0.70, end_age);
	// Authored filaments and wake, also used when mesh rounds are disabled.
	vec4 flow = texture(w2_flow, vec2(muzzle_px * 0.016 - age * 1.8, 0.5 + y * 0.06));
	streak *= clamp(flow.r * 1.6, 0.0, 1.0);
	head *= clamp(flow.r + flow.a, 0.0, 1.0);
	wake *= flow.b;
	float ions = flow.g;
	vec3 violet = vTint.rgb;
	vec3 colour = violet * (streak * 3.0 + wake * ions * 0.18);
	colour += vec3(0.92, 0.86, 1.0) * (head * 5.5 + streak * 1.3);
	return vec4(colour * fx_gain * min(vTint.a / 3.0, 1.0), clamp(max(head, max(streak, wake * 0.15)), 0.0, 1.0));
}
void fragment() {
	float s = vTrace.x; float y = vTrace.y; float age = vTrace.z; float flight = vTrace.w;
	float lag = age - s * flight;
	if (vShape.w > 0.0) {
		if (s < 0.0 || s > vShape.x || lag < 0.0 || lag >= vShape.w) { discard; }
		// Lock the authored ion strands to passage time, with no scrolling or second head.
		vec4 flow = texture(w2_flow, vec2(s * flight * 5.0 + vPhase, y + 0.5));
		float mask = mix(flow.b, flow.r, 0.35) * (1.0 - smoothstep(0.0, 0.5, abs(y)));
		if (vShape.z > 0.0) { mask *= smoothstep(0.0, vShape.z, abs(y)); }
		float cooling = 1.0 - smoothstep(0.0, vShape.w, lag);
		float gain = mix(1.0, 0.55 * smoothstep(0.0, 0.025, lag), fx_calm);
		ALBEDO = vTint.rgb * vTint.a * fx_gain * gain * mask;
		ALPHA = cooling * mask;
	} else {
		if (vShape.z > 0.0 && s > 1.0) { discard; }
		vec4 light = gauss_light(s, y, age, flight, max(lag, 0.0));
		ALBEDO = light.rgb;
		ALPHA = light.a;
	}
}
"""

# Issue 3130: Round 3D volumetric beam cylinder shader applied to authored Blender w2_beam_tube.glb.
# Uses premultiplied occluding dark-tinted plasma sheath + cylindrical Fresnel + helical HDR braided cores
# sampled from authored Blender w2_weapon_flow.png, driven strictly by faction_looks.json colours.
const W2_BEAM_TUBE := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform sampler2D w2_flow : filter_linear, repeat_enable;
uniform vec3 tint = vec3(1.0, 0.65, 0.20);
uniform vec3 sheath_tint = vec3(0.14, 0.06, 0.02);
uniform float born = 0.0;
uniform float lifetime = 0.5;
uniform float style = 0.0;
uniform float beam_len = 30.0;
uniform float taper_end = 0.58;
uniform float seed = 0.0;
uniform float power = 1.6;
varying vec2 vUv;
varying float vLayer;
varying float vAge;
varying vec3 vNormal;
varying vec3 vWorldPos;
void vertex() {
	float age = scene_t - born;
	vUv = UV;
	vLayer = COLOR.r;
	vAge = age;
	if (age < 0.0 || age >= lifetime) {
		vNormal = vec3(0.0, 1.0, 0.0);
		vWorldPos = vec3(0.0);
		""" + HIDE + """
	} else {
		float s = clamp(VERTEX.x, 0.0, 1.0);
		float taper = mix(1.0, taper_end, s);
		vec3 pos = vec3(VERTEX.x, VERTEX.y * taper, VERTEX.z * taper);
		vec4 wp = MODEL_MATRIX * vec4(pos, 1.0);
		vWorldPos = wp.xyz;
		vNormal = snorm((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
		POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * wp);
	}
}
void fragment() {
	float age = vAge;
	float life = max(lifetime, 0.001);
	if (age < 0.0 || age >= life) { discard; }
	float s = clamp(vUv.x, 0.0, 1.0);
	float t = age * mix(1.0, 0.34, fx_calm);
	float len_k = clamp(beam_len / 42.0, 0.45, 2.2);
	float env = smoothstep(0.0, mix(0.035, 0.12, fx_calm), age) * (1.0 - smoothstep(life * 0.68, life, age));
	float edge_s = clamp(0.22 / max(beam_len, 0.5), 0.001, 0.025);
	float ends = smoothstep(0.0, edge_s, s) * (1.0 - smoothstep(1.0 - edge_s, 1.0, s));
	float ndv = abs(dot(snorm(vNormal), snorm(CAMERA_POSITION_WORLD - vWorldPos)));
	float edge_soft = smoothstep(0.0, 0.45, ndv);
	float cyl = spow(clamp(ndv, 0.001, 1.0), 0.75) * edge_soft;
	float rim = spow(clamp(1.0 - ndv, 0.0, 1.0), 1.6) * smoothstep(0.0, 0.38, ndv);
	vec2 uv_a = vec2(s * len_k * 3.4 - t * 3.8 + seed, vUv.y * 2.0 + s * 1.4 - t * 1.2);
	vec2 uv_b = vec2(s * len_k * 5.2 - t * 5.4 + seed * 1.7, vUv.y * 3.0 - s * 2.1 + t * 1.8);
	vec4 f1 = texture(w2_flow, uv_a);
	vec4 f2 = texture(w2_flow, uv_b);
	float braid = clamp(f1.r * 0.65 + f2.r * 0.55, 0.0, 1.25);
	float conv = clamp(f1.g * 0.6 + f2.g * 0.4, 0.0, 1.0);
	float spark = clamp(f2.a, 0.0, 1.0);
	vec3 hot = mix(tint, vec3(0.96, 0.97, 1.0), 0.36);
	vec3 prism_col = mix(vec3(0.30, 0.84, 1.0), vec3(0.82, 0.46, 1.0), clamp(0.5 + 0.5 * sin(vUv.y * 6.283185 + s * 8.0), 0.0, 1.0));
	float is_glass = step(1.5, style) * (1.0 - step(3.5, style));
	float is_ion = step(0.5, style) * (1.0 - step(1.5, style));
	float is_eclipse = step(3.5, style);
	vec3 accent = mix(tint, prism_col, is_glass * 0.65);
	vec3 colour = vec3(0.0);
	float cover = 0.0;
	if (vLayer < 0.25) {
		// Outer 3D cylinder: restrained dark-tinted occluding plasma sheath tapering cleanly to zero at silhouette
		float density = conv * cyl;
		cover = clamp(density * mix(0.48, 0.68, is_eclipse), 0.0, 0.72);
		colour = sheath_tint * cover + accent * (rim * conv * 0.38 + spark * is_ion * 0.45 * edge_soft);
	} else if (vLayer < 0.75) {
		// Mid 3D cylinder: rotating helical plasma braids and arcs wrapping the core
		float helix = smoothstep(0.28, 0.82, braid) * cyl;
		float arc_boost = is_ion * smoothstep(0.55, 0.92, f2.a) * mix(1.0, 0.45, fx_calm);
		cover = helix * 0.28;
		colour = accent * (helix * 0.72 + arc_boost * 0.95) + hot * (helix * 0.32);
	} else {
		// Inner 3D cylinder: dense saturated braided HDR core strictly gated by authored flow mask
		float core_mask = clamp(braid * 0.88 + conv * 0.32, 0.0, 1.35);
		float pulse = 0.84 + 0.16 * sin(s * 85.0 - t * 26.0 + seed * 6.283);
		cover = clamp(core_mask * 0.24 * cyl, 0.0, 0.36);
		colour = (hot * (core_mask * 1.05 * pulse) + accent * (core_mask * 0.30)) * cyl;
	}
	float k_env = env * ends * power;
	ALBEDO = clamp(colour * k_env * fx_gain, 0.0, 512.0);
	ALPHA = clamp(cover * env * ends, 0.0, 0.92);
}
"""

# Issue 3130: 3D heavy-gun muzzle flare petals and concentric shock collar shader
# applied to authored Blender w2_muzzle_petals.glb, sampling authored w2_weapon_flow.png.
const W2_MUZZLE_PETALS := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + COMMON + """
uniform sampler2D w2_flow : filter_linear, repeat_enable;
uniform vec3 tint = vec3(1.0, 0.65, 0.20);
uniform float born = 0.0;
uniform float lifetime = 0.22;
uniform float seed = 0.0;
uniform float power = 1.6;
varying vec2 vUv;
varying vec3 vMask;
varying float vU;
void vertex() {
	float age = scene_t - born;
	float life = max(lifetime, 0.001);
	vUv = UV;
	vMask = COLOR.rgb;
	vU = clamp(age / life, 0.0, 1.0);
	if (age < 0.0 || age >= life) {
		""" + HIDE + """
	} else {
		float u = vU;
		float collar = COLOR.b;
		float expand = mix(0.55, 1.35, 1.0 - spow(1.0 - u, 2.4));
		float petal_reach = mix(0.45, 1.18, 1.0 - spow(1.0 - u, 3.0));
		vec3 pos = VERTEX;
		pos.x *= mix(petal_reach, 1.0 + u * 1.4, collar);
		pos.yz *= mix(0.75 + 0.45 * u, expand * 1.35, collar);
		POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * (MODEL_MATRIX * vec4(pos, 1.0)));
	}
}
void fragment() {
	float u = vU;
	float collar = vMask.b;
	float inner = vMask.g;
	vec4 wf = texture(w2_flow, vec2(vUv.x * 2.2 - u * 2.5 + seed, vUv.y * 1.8 + seed));
	float fade = smoothstep(0.0, 0.12, u) * spow(1.0 - u, mix(1.7, 1.25, collar));
	float tip_fade = 1.0 - smoothstep(0.55, 1.0, vUv.x);
	float petal_mask = clamp(wf.r * 1.25 + wf.a * 0.25, 0.0, 1.25) * tip_fade;
	float collar_mask = clamp(wf.g * 1.15 + wf.b * 0.20, 0.0, 1.20);
	float body = mix(petal_mask, collar_mask, collar);
	vec3 hot = mix(tint, vec3(0.98, 0.98, 1.0), mix(0.32, 0.58, inner));
	vec3 col = mix(tint, hot, mix(1.0 - vUv.x, 0.45, collar));
	ALBEDO = clamp(col * body * fade * power * mix(1.0, 0.52, fx_calm) * fx_gain, 0.0, 512.0);
	ALPHA = clamp(body * fade, 0.0, 1.0);
}
"""
