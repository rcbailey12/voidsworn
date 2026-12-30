extends RefCounted
# Shared Hollow Sun shader library (issue #2662, R512 / R517, Fidelity upgrades 1, 5, 7).
# One palette, Doppler law, and photon-ring profile shared by the battle sky-shader layer
# (world_sky.gd), the campaign map 3D Hollow Sun (ui/campaign/map3d_shaders.gd), and the
# flagship podium / dead-star 3D Hollow Sun (world.gd:dead_star / build_hollow_sun_backdrop).

const STAGE_SPECS := {
	1: {
		"id": "SKY-HS1",
		"width_deg": 1.5,
		"gain": 0.45,
		"r_out": 2.55,
		"turb": 0.36,
		"doppler": 0.38,
		"tilt": 0.22,
		"spin_speed": 0.075,
		"ring_peak": 1.9,
	},
	2: {
		"id": "SKY-HS2",
		"width_deg": 3.5,
		"gain": 0.70,
		"r_out": 3.15,
		"turb": 0.72,
		"doppler": 0.56,
		"tilt": 0.24,
		"spin_speed": 0.105,
		"ring_peak": 2.0,
	},
	3: {
		"id": "SKY-HS3",
		"width_deg": 7.8,
		"gain": 1.00,
		"r_out": 3.75,
		"turb": 1.00,
		"doppler": 0.72,
		"tilt": 0.25,
		"spin_speed": 0.135,
		"ring_peak": 2.15,
	},
}

const SKY_WIDTH_SCALE := 1.4
const RUN16_MAX_SUPPORT_DEG := 9.8
const DEFAULT_SIZE_SCALE := 2.0
const MAX_SIZE_SCALE := 3.0
const SKY_ROLL_DEG := -11.0
# Tangent-plane extent of the visible disc and shadow. The much wider, faint
# background deflection has no solid silhouette and does not reserve HUD space.
const DISC_EXTENT := Vector2(1.16, 0.58)

static func stage_spec(stage: int) -> Dictionary:
	return STAGE_SPECS[clampi(stage, 1, 3)]


static func sky_half_width(stage: int, size_scale := DEFAULT_SIZE_SCALE) -> float:
	return deg_to_rad(float(stage_spec(stage)["width_deg"]) * 0.5 * SKY_WIDTH_SCALE) * size_scale


static func sky_support_radius(stage: int, size_scale := DEFAULT_SIZE_SCALE) -> float:
	return minf(sky_half_width(stage, 1.0) * 1.91 + deg_to_rad(1.5), deg_to_rad(RUN16_MAX_SUPPORT_DEG)) * size_scale


static func sky_disc_extent(stage: int, size_scale := DEFAULT_SIZE_SCALE) -> Vector2:
	return DISC_EXTENT * sky_half_width(stage, size_scale)


# Shared GLSL helpers used verbatim in both world_sky.gd and map3d_shaders.gd.
const SHARED_COLOR_LIB := """
// Shared Hollow Sun 3-zone ember blackbody ramp (ivory ISCO -> solar ember -> smoked crimson).
vec3 hs_blackbody_color(float u) {
	vec3 hot = vec3(1.0, 0.93, 0.80);
	vec3 warm = vec3(1.0, 0.54, 0.18);
	vec3 cool = vec3(0.55, 0.12, 0.04);
	vec3 c = mix(hot, warm, smoothstep(0.0, 0.30, u));
	return mix(c, cool, smoothstep(0.30, 1.0, u));
}

// Shared colour shift stays within the Sun's ember look.
vec3 hs_doppler_tint(vec3 c, float dop, float strength) {
	c = mix(c, c * vec3(0.84, 0.96, 1.20), clamp(dop, 0.0, 1.0) * 0.35 * strength);
	c = mix(c, c * vec3(1.12, 0.78, 0.62), clamp(-dop, 0.0, 1.0) * 0.35 * strength);
	return c;
}

// Analytic Doppler look for the map, podium, Low and cubemap.
vec3 hs_apply_doppler(vec3 c, float dop, float strength) {
	float beam = pow(clamp(1.0 + 0.55 * strength * dop, 0.34, 1.82), 2.1);
	return hs_doppler_tint(c * beam, dop, strength);
}

// Local plasma temperature and photon-ring contrast, shared by spatial and sky variants.
float hs_plasma_temperature(float u, float filament, float lane, float micro) {
	return clamp(u * 1.05 - (0.30 * filament + 0.20 * micro) * (1.0 - u) + 0.25 * lane * u, 0.0, 1.0);
}

float hs_ring_structure(float filament) {
	return mix(0.55, 1.35, smoothstep(0.20, 0.80, filament));
}

// Shared razor photon-ring profile: tight pixel-aware core plus restrained inner optical halo.
float hs_photon_ring_profile(float dr, float rw_core, float rw_halo) {
	float x1 = dr / max(rw_core, 1e-5);
	float x2 = (dr - rw_halo * 0.35) / max(rw_halo, 1e-5);
	return exp(-x1 * x1) + exp(-x2 * x2) * 0.16;
}
"""


# Route the 3D dead-star / podium Hollow Sun shaders (world_shaders.gd DISC, disc_soft, DISC_HAZE,
# LENS) through SHARED_COLOR_LIB so battle sky, campaign map, and flagship podium share one
# blackbody ramp, relativistic Doppler law, and pixel-aware photon-ring profile.
static func _swap_required(code: String, from: String, to: String) -> String:
	if code.is_empty():
		return ""
	if code.count(from) != 1 or from == to:
		push_warning("Hollow Sun shader rewrite did not match; using the base shader")
		return ""
	return code.replace(from, to)


static func shared_disc_shader(base_code: String) -> String:
	var out := _swap_required(base_code, "global uniform float scene_t;", "global uniform float scene_t;\n" + SHARED_COLOR_LIB)
	out = _swap_required(out,
		"\tvec3 c = mix(hot, warm, smoothstep(0.0, 0.3, u));\n\tc = mix(c, cool, smoothstep(0.3, 1.0, u));\n\treturn c * (2.6 - 2.0 * u);",
		"\tvec3 c = hs_blackbody_color(hs_plasma_temperature(u, sp, 1.0 - sp2, sp2));\n\treturn c * (2.6 - 2.0 * u);"
	)
	out = _swap_required(out,
		"\tc *= 1.0 + 0.85 * dop;\n\tc = mix(c, c * vec3(0.8, 0.95, 1.25), clamp(dop, 0.0, 1.0) * 0.4);",
		"\tc = hs_apply_doppler(c, clamp(dop, -1.0, 1.0), 0.72);"
	)
	return base_code if out.is_empty() else out


static func shared_haze_shader(base_code: String) -> String:
	var out := _swap_required(base_code, "global uniform float scene_t;", "global uniform float scene_t;\n" + SHARED_COLOR_LIB)
	out = _swap_required(out,
		"\tvec3 c = mix(hot, cool, smoothstep(0.1, 0.9, u)) * (2.0 - 1.5 * u);\n\tvec3 tang = normalize((MODEL_MATRIX * vec4(-q.y, 0.0, q.x, 0.0)).xyz);\n\tc *= 1.0 + 0.6 * dot(tang, V);",
		"\tvec3 c = hs_blackbody_color(u) * (2.0 - 1.5 * u);\n\tvec3 tang = normalize((MODEL_MATRIX * vec4(-q.y, 0.0, q.x, 0.0)).xyz);\n\tc = hs_apply_doppler(c, clamp(dot(tang, V), -1.0, 1.0), 0.55);"
	)
	return base_code if out.is_empty() else out


static func shared_lens_shader(base_code: String) -> String:
	var out := _swap_required(base_code, "global uniform float scene_t;", "global uniform float scene_t;\n" + SHARED_COLOR_LIB)
	out = _swap_required(out,
		"\tvec3 c = mix(vec3(1.0, 0.92, 0.8), vec3(1.0, 0.55, 0.2), smoothstep(0.0, 0.35, u));\n\tc = mix(c, vec3(0.55, 0.12, 0.04), smoothstep(0.35, 1.0, u)) * (2.2 - 1.6 * u);",
		"\tvec3 c = hs_blackbody_color(hs_plasma_temperature(u, sp, 1.0 - sp, 0.35)) * (2.2 - 1.6 * u);"
	)
	out = _swap_required(out,
		"\tc *= 1.0 + 0.45 * beam;\n\tc = mix(c, c * vec3(0.85, 0.97, 1.2), clamp(beam, 0.0, 1.0) * 0.35);\n\tc = mix(c, c * vec3(1.1, 0.8, 0.65), clamp(-beam, 0.0, 1.0) * 0.35);",
		"\tc = hs_apply_doppler(c, clamp(beam, -1.0, 1.0), 0.48);"
	)
	out = _swap_required(out,
		"\tfloat r1 = (ts - 1.02) / 0.011;   // signed: squared by hand, never pow()\n\tfloat r2 = (ts - 1.06) / 0.05;\n\tfloat ring = (exp(-r1 * r1) * 3.2 * (1.0 + 0.25 * beam) + exp(-r2 * r2) * 0.35) * photon;",
		"\tfloat fw_ts = max(fwidth(ts) * 1.15, 0.011);\n\tfloat ring = hs_photon_ring_profile(ts - 1.02, fw_ts, max(fw_ts * 4.5, 0.05)) * 3.2 * (0.011 / fw_ts) * (1.0 + 0.25 * beam) * photon * hs_ring_structure(mix(0.5, sp, 1.0 - smoothstep(0.02, 0.08, fw_ts)));"
	)
	return base_code if out.is_empty() else out


# Cone-culled Schwarzschild geodesic Hollow Sun layer for world_sky.gd (SKY).
const SKY_HOLLOW_SUN := SHARED_COLOR_LIB + """
uniform float hs_enabled = 0.0;
uniform int hs_stage = 0;
uniform vec3 hs_dir = vec3(0.35, -0.18, -0.92);
uniform vec3 hs_right = vec3(0.93, 0.0, 0.36);
uniform vec3 hs_up = vec3(0.06, 0.98, -0.18);
uniform float hs_ang = 0.0567;
uniform vec2 hs_disc_extent;
uniform float hs_cos_cone = 0.985;
uniform float hs_gain = 1.0;
uniform float hs_tilt = 0.25;
uniform float hs_r_out = 3.75;
uniform float hs_turb = 1.0;
uniform float hs_doppler = 0.72;
uniform float hs_ring_peak = 2.15;
uniform float hs_spin_speed = 0.0;
uniform float hs_spin_offset = 0.0;
uniform int hs_quality = 2;
uniform float hs_lensing = 1.0;
uniform bool hs_fine_march = false; // Ray diagnostic only. The player path keeps the existing march.
uniform bool hs_crown = false; // Opt-in player battle sky broken crown arch (default off elsewhere).
uniform sampler2D hs_dither_tex : filter_nearest, repeat_enable;
uniform vec2 hs_dither_tiles = vec2(60.0, 33.75);
uniform sampler2D hs_disc_tex : filter_linear_mipmap, repeat_enable;

// Only the disc needs the geodesic march. The much wider dust light and weak lens are analytic.
const float HS_OUTER_FADE_END = 0.72;

float hs_cone_extent() {
	return sqrt(max(1.0 - hs_cos_cone * hs_cos_cone, 1e-8));
}

// Inverse point-lens map in the tangent plane. The source radius changes sign
// inside the Einstein radius, stretching the *same* background into tangential arcs.
// Clamp inside the opaque shadow and taper the deflection smoothly to identity.
float hs_lens_scale(float cone_r, float shadow_r) {
	return 1.0 - (1.81 * (1.0 + 0.65 * smoothstep(1.55, 3.0, shadow_r)) * (1.0 - smoothstep(0.52, 0.96, cone_r))) / max(shadow_r * shadow_r, 1.0);
}

vec3 hs_background_ray(vec3 d, float cone_r, float shadow_r) {
	vec3 axis = hs_dir * dot(hs_dir, d);
	return normalize(axis + (d - axis) * hs_lens_scale(cone_r, shadow_r));
}

float hs_scattered_light(float cone_r, float shadow_r, float approaching) {
	float r = max(shadow_r - 1.0, 0.0);
	float wings = 0.57 * exp(-r * 1.18) + 0.43 * exp(-r * r * 0.060);
	float fade = 1.0 - smoothstep(0.42, 1.0, cone_r);
	return wings * fade * (1.0 + 0.27 * hs_doppler * approaching) * hs_gain;
}

float hs_h2(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hs_n2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hs_h2(i), hs_h2(i + vec2(1.0, 0.0)), f.x),
		mix(hs_h2(i + vec2(0.0, 1.0)), hs_h2(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Issue 4368 (note_036): azimuthally periodic 2D value noise with integer lattice wrap
// so Low-quality and cubemap paths have zero atan() seam across -PI / +PI.
float hs_pn2(vec2 p, int period_x) {
	int px_i = max(period_x, 1);
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	int ix0 = int(i.x);
	int iy0 = int(i.y);
	int x0 = ((ix0 % px_i) + px_i) % px_i;
	int x1 = (x0 + 1) % px_i;
	float fy0 = float(iy0);
	float fy1 = float(iy0 + 1);
	return mix(mix(hs_h2(vec2(float(x0), fy0)), hs_h2(vec2(float(x1), fy0)), f.x),
		mix(hs_h2(vec2(float(x0), fy1)), hs_h2(vec2(float(x1), fy1)), f.x), f.y);
}

// Circular orbital speed projected onto the photon direction. The conserved axial
// impact parameter keeps the approaching limb on the same side in every lensed image.
// In units r_s = 1, the Schwarzschild lapse times orbital speed is sqrt(0.5 / r).
float hs_disc_los_speed(float axial_impact, float r) {
	return 0.70710678 * axial_impact / (r * sqrt(r));
}

// Relative to the transverse ray at the same radius. Cap the shift for the game's HDR budget.
float hs_disc_frequency_ratio(float los_speed, float strength) {
	return 1.0 / (1.0 - clamp(los_speed * strength, -0.44, 0.32));
}

// Issue 4368 (note_036): bounded dual-phase periodic orbital flow.
// Two half-cycle-offset sheared phases blend with a smooth C1 cosine weight so
// Keplerian shear never winds into flat moire rings at large clocks (600..36000 s)
// while keeping calm, continuous orbital motion. Period is PI (exact half-turn of TAU).
const float HS_FLOW_PERIOD = 3.14159265359;
const float HS_FLOW_PHASE_B_PHI = 2.39996323;

vec3 hs_flow_phases(float disc_t) {
	float cyc = disc_t / HS_FLOW_PERIOD;
	float p0 = fract(cyc);
	float p1 = fract(cyc + 0.5);
	float t0 = (p0 - 0.5) * HS_FLOW_PERIOD;
	float t1 = (p1 - 0.5) * HS_FLOW_PERIOD;
	float w1 = 0.5 - 0.5 * cos(6.28318530718 * p1);
	return vec3(t0, t1, w1);
}

void hs_eval_disc_phase(float u, float outer_edge, float phi_s, float log_r,
		float dop, float grazing, int disc_quality, float footprint,
		out vec3 emit_out, out float alpha_out) {
	float fil = 0.65;
	float eddy = 0.55;
	float lane = 0.0;
	float micro = 0.5;
	float fine_structure = 1.0;
	float radial_env = smoothstep(0.0, 0.055, u) * outer_edge * outer_edge;
	if (disc_quality >= 2) {
		float orbit = phi_s * (1.0 / 6.28318530718);
		vec2 uv1 = vec2(orbit + log_r * 0.24, u);
		vec4 t1 = textureLod(hs_disc_tex, uv1, log2(max(footprint, 1.0)));
		// Broad eddies bend the finer filaments across radii so they don't trace even rings.
		vec2 warp = vec2(t1.g - 0.5, t1.g - t1.a);
		vec2 uv2 = vec2(orbit + log_r * 0.37 + 0.31, u * 1.4 + 0.17) + warp * vec2(0.035, 0.075);
		vec4 t2 = textureLod(hs_disc_tex, uv2, log2(max(footprint * 1.4, 1.0)));
		fil = mix(t1.r, t2.r, 0.38);
		eddy = mix(t1.g, t2.g, 0.30);
		lane = smoothstep(0.22, 0.72, t1.b * (0.50 + t2.g * 0.40) + t2.b * 0.46);
		// Preserve the authored azimuthal wrap. The third tap only adds fine radial structure
		// when the ray footprint is small enough to resolve it.
		float fine_weight = 0.42 * (1.0 - smoothstep(4.0, 18.0, footprint));
		micro = t2.a;
		if (fine_weight > 0.001) {
			vec2 uv3 = vec2(orbit + log_r * 0.47 + 0.17, u * 2.7 + 0.42) + warp * vec2(0.022, 0.053);
			float grain = textureLod(hs_disc_tex, uv3, log2(max(footprint * 2.7, 1.0))).a;
			micro = mix(micro, grain, fine_weight);
		}
		float braid = smoothstep(0.17, 0.76, t1.g * 0.46 + t2.a * 0.54);
		fine_structure = mix(0.50, 1.16, braid);
		// Soften the luminous inner edge at different radii in each eddy. The separate photon ring stays sharp.
		radial_env = smoothstep(0.0, mix(0.045, 0.105, eddy), u) * outer_edge * outer_edge;
	} else {
		float ang_u = phi_s * (1.0 / 6.28318530718);
		float p1 = hs_pn2(vec2(ang_u * 18.0 + log_r * 5.0, u * 6.0), 18);
		float p2 = hs_pn2(vec2(ang_u * 36.0 - log_r * 4.0, u * 12.0 + 3.1), 36);
		fil = 0.5 * p1 + 0.5 * p2;
		eddy = p1;
		lane = smoothstep(0.62, 0.88, p2);
		micro = p2;
	}
	float turb_k = clamp(hs_turb, 0.25, 1.15);
	float streak = mix(0.85, 0.42 + 0.95 * fil + 0.30 * micro, turb_k);
	float clump = mix(0.90, 0.55 + 0.72 * eddy, turb_k);
	float dust_cut = 1.0 - lane * (0.48 * turb_k) * smoothstep(0.10, 0.45, u);
	if (disc_quality >= 2) {
		streak = mix(0.85, 0.18 + 1.45 * fil + 0.31 * micro, turb_k);
		clump = mix(0.90, 0.43 + 1.02 * eddy, turb_k);
		dust_cut = 1.0 - smoothstep(0.20, 0.83, lane) * (0.85 * turb_k) * smoothstep(0.025, 0.33, u);
	}
	float dens = radial_env * streak * clump * dust_cut;

	// Blackbody temperature ramp with subtle hot filament highlight
	float temp_u = clamp(u * 1.05 - 0.10 * fil * (1.0 - u), 0.0, 1.0);
	if (disc_quality >= 2) {
		temp_u = hs_plasma_temperature(u, fil, lane, micro);
	}
	float shift = 1.0;
	if (disc_quality > 0) {
		shift = hs_disc_frequency_ratio(dop, hs_doppler);
		temp_u = clamp(temp_u - 0.30 * (shift - 1.0), 0.0, 1.0);
	}
	vec3 c = hs_blackbody_color(temp_u);
	// Spread light over the wider image without painting a bright orange band.
	// Only the hot, approaching inner rim crosses the glow threshold.
	float radial_lum = mix(1.15, 0.22, pow(u, 0.72));
	c *= radial_lum;
	// Slight optical thickening when disc is viewed near edge-on
	c *= 1.0 + 0.42 * grazing * grazing;
	if (disc_quality > 0) {
		// Specific intensity scales as frequency cubed. Faster gas shifts toward the hot ivory end.
		c = hs_doppler_tint(c, (shift - 1.0) * 3.0, 1.0);
		c = mix(c, vec3(1.0, 0.98, 0.93), 0.55 * smoothstep(1.22, 1.55, shift) * (1.0 - smoothstep(0.06, 0.48, u)));
		c *= shift * shift * shift;
	} else {
		c = hs_apply_doppler(c, dop, hs_doppler);
	}
	// Stage 1 is cooler and paler so it reads as a distant dark eye with a pale ember rim
	if (hs_stage == 1) {
		c = mix(c, vec3(dot(c, vec3(0.3, 0.59, 0.11))) * vec3(1.04, 0.92, 0.80), 0.28);
	}
	emit_out = c * dens * hs_gain * fine_structure;
	// A shoulder, not a hard ceiling. Grade the final emitted light so knot-to-knot
	// contrast survives in the HDR core without blooming the whole limb.
	if (disc_quality > 0) {
		float excess = max(max(emit_out.r, max(emit_out.g, emit_out.b)) - 2.0, 0.0);
		emit_out *= 1.0 / (1.0 + 0.22 * excess);
	} else {
		// Keep Low and the static cube on the previous light budget.
		float peak = max(c.r, max(c.g, c.b));
		emit_out *= min(1.0, 1.28 / max(peak, 1e-4));
	}
	alpha_out = clamp(dens * (1.35 + 0.65 * grazing), 0.0, 0.96);
}

// Evaluate accretion disc emission and optical opacity at polar disc hit (r_hit, phi_hit).
void hs_eval_disc_sample(float r_hit, float r_in, float r_outer, float phi_hit,
		float dop, float grazing, float disc_t, int disc_quality, float pixel_footprint,
		out vec3 emit_out, out float alpha_out) {
	float u = clamp((r_hit - r_in) / max(r_outer - r_in, 1e-4), 0.0, 1.0);
	float inner_edge = smoothstep(0.0, 0.055, u);
	float outer_edge = 1.0 - smoothstep(0.52, 1.0, u);
	// Smooth radial envelope: hot bright inner ISCO tapering into delicate wispy outer tails
	float radial_env = inner_edge * outer_edge * outer_edge;
	if (radial_env < 1e-4) {
		emit_out = vec3(0.0);
		alpha_out = 0.0;
		return;
	}
	// Keplerian differential shear: inner orbits advance faster than outer orbits,
	// evaluated with bounded dual-phase linear emission/opacity crossfading so shear stays crisp
	// and mean brightness/opacity stay flat across every crossover at any clock.
	float omega = 1.0 / pow(max(r_hit / r_in, 1.0), 1.45);
	vec3 ph = hs_flow_phases(disc_t);
	float phi_a = phi_hit + ph.x * omega;
	float phi_b = phi_hit + ph.y * omega + HS_FLOW_PHASE_B_PHI;
	float w_b = ph.z;
	float w_a = 1.0 - w_b;
	float log_r = log(max(r_hit / r_in, 1.0));
	float footprint = 1.0;
	if (disc_quality >= 2) {
		// Convert the angular pixel to a texture footprint. Grazing crossings spread it
		// over more of the disc, especially on the compressed lensed images.
		float texels = float(textureSize(hs_disc_tex, 0).y);
		footprint = pixel_footprint * texels / (max(r_outer - r_in, 0.1) * max(1.0 - grazing * 0.65, 0.45));
	}
	if (w_a < 0.001) {
		hs_eval_disc_phase(u, outer_edge, phi_b, log_r, dop, grazing, disc_quality, footprint, emit_out, alpha_out);
	} else if (w_b < 0.001) {
		hs_eval_disc_phase(u, outer_edge, phi_a, log_r, dop, grazing, disc_quality, footprint, emit_out, alpha_out);
	} else {
		vec3 emit_a, emit_b;
		float alpha_a, alpha_b;
		hs_eval_disc_phase(u, outer_edge, phi_a, log_r, dop, grazing, disc_quality, footprint, emit_a, alpha_a);
		hs_eval_disc_phase(u, outer_edge, phi_b, log_r, dop, grazing, disc_quality, footprint, emit_b, alpha_b);
		emit_out = mix(emit_a, emit_b, w_b);
		alpha_out = mix(alpha_a, alpha_b, w_b);
	}
}

float hs_ring_filament(float phi, float disc_t, float pixel_r, bool use_texture) {
	float ring_t = mod(disc_t, 6.28318530718);
	float orbit = (phi + ring_t) / 6.28318530718;
	if (use_texture) {
		// At the ring, azimuthal resolution is proportional to radius in pixels.
		float footprint = pixel_r * float(textureSize(hs_disc_tex, 0).x) / 6.28318530718;
		return textureLod(hs_disc_tex, vec2(orbit + 0.04, 0.07), log2(max(footprint, 1.0))).r;
	}
	// Periodic analytic fallback for Low and the static cubemap.
	return 0.5 + (0.20 * sin(5.0 * (phi + ring_t)) + 0.15 * cos(9.0 * (phi + ring_t)))
		* (1.0 - smoothstep(0.18, 0.45, pixel_r));
}

// Opt-in player battle sky broken crown arch profile (P1-04 Slice 2, outside cubemap).
vec2 hs_sky_crown_profile(int st, float b_norm, float side, float elev, float fil) {
	float u = clamp((b_norm - 1.05) * 2.0, 0.0, 1.0);
	float up_e = smoothstep(0.08, 0.58, elev);
	float inner_win = smoothstep(1.01, 1.07, b_norm);
	if (st <= 1) {
		float d_hi = (u - 0.16) / 0.11;
		float outer_win = 1.0 - smoothstep(1.22, 1.38, b_norm);
		float crest = exp(-d_hi * d_hi) * up_e * inner_win * outer_win * (0.85 + 0.45 * fil);
		return vec2(crest * 1.35, clamp(crest * 0.72, 0.0, 0.68));
	}
	if (st == 2) {
		float arch_u = 0.16 + 0.30 * (1.0 - side * side);
		float d_arch = (u - arch_u) / (0.15 + 0.07 * (1.0 - side * side));
		float outer_win = 1.0 - smoothstep(1.36, 1.54, b_norm);
		float bent = exp(-d_arch * d_arch) * up_e * inner_win * outer_win;
		float fill = (1.0 - smoothstep(0.08, arch_u + 0.08, u)) * up_e * inner_win * outer_win * 0.34;
		return vec2((bent * 1.24 + fill) * (0.68 + 0.56 * fil), clamp(bent * 0.38, 0.0, 0.38));
	}
	float d_base = (u - 0.18) / 0.15; float gap_x = (side - 0.04) / 0.22;
	float la = (side + 0.46) / 0.26; float lr = (u - (0.56 + 0.12 * fil)) / 0.20;
	float ra = (side - 0.42) / 0.21; float rr_s = (u - (0.44 + 0.10 * fil)) / 0.17;
	float outer_win = 1.0 - smoothstep(1.44, 1.64, b_norm);
	float sh_gate = smoothstep(0.18, 0.54, elev) * inner_win * outer_win;
	float shoulders = (exp(-la * la - lr * lr) * 1.36 + exp(-ra * ra - rr_s * rr_s) * 1.12) * sh_gate * (0.56 + 0.80 * fil);
	float base_arch = exp(-d_base * d_base) * up_e * inner_win * outer_win * (1.0 - 0.48 * exp(-gap_x * gap_x)) * (0.62 + 0.62 * fil);
	return vec2(base_arch + shoulders * 1.08, clamp(shoulders * 0.42, 0.0, 0.54));
}

vec3 hs_sky_crown_color(int st, vec3 base_col, float b_norm, vec2 crown, bool is_geodesic) {
	float u = clamp((b_norm - 1.05) * 2.0, 0.0, 1.0);
	vec3 hot_tint = st <= 1 ? vec3(1.0, 0.96, 0.90) * 1.45 : vec3(1.0, 0.88, 0.66) * (1.65 - 0.45 * u);
	float energy = max(base_col.r, max(base_col.g, base_col.b));
	vec3 rgb = mix(base_col, hot_tint * energy, crown.y) * crown.x;
	float cap = is_geodesic ? (st <= 1 ? 1.35 : (st == 2 ? 1.60 : 1.65)) : 1.28;
	return rgb * min(1.0, cap / max(max(rgb.r, max(rgb.g, rgb.b)), 1e-4));
}

// Fast analytic Hollow Sun for Low quality and the static cubemap reflection pass.
void hs_eval_analytic(vec2 q, float theta_shadow, float spx, float disc_t, bool for_cubemap,
		out vec3 sun_col_out, out float bg_trans_out) {
	float b_norm = length(q) / max(theta_shadow, 1e-5);
	float ang = atan(q.y, q.x);
	float px_norm = spx / max(theta_shadow, 1e-5);
	float dop_x = q.x / max(length(q), 1e-5);
	float sh_mask = 1.0 - smoothstep(0.985 - px_norm, 1.015 + px_norm, b_norm);
	float r_outer_norm = hs_r_out;

	// Tilted equatorial disc intersection (analytical ellipse in screen plane)
	float sin_t = max(sin(hs_tilt), 0.12);
	vec2 eq = vec2(q.x, q.y / sin_t) / max(theta_shadow, 1e-5);
	float r_eq = length(eq);
	vec3 acc = vec3(0.0);
	float trans = 1.0;

	// Front half of disc (y < 0 passes in front of shadow)
	bool is_front = q.y < 0.0;
	if (is_front && r_eq > 1.05 && r_eq < r_outer_norm) {
		vec3 de; float da;
		hs_eval_disc_sample(r_eq, 1.05, r_outer_norm, atan(eq.y, eq.x), dop_x, 1.0 - sin_t, disc_t, 0, 0.0, de, da);
		acc += trans * de;
		trans *= (1.0 - da);
	}
	// Shadow blocks everything behind front disc
	trans *= (1.0 - sh_mask);

	// Lensed upper & lower arches hugging the shadow (from campaign map BH_LENSED geometry)
	float elev = sin(ang);
	float across = abs(elev);
	float up = step(0.0, elev);
	bool crown_upper = !for_cubemap && hs_crown && elev > 0.0;
	float w_out = crown_upper ? 1.60 : mix(1.28, 1.46, up);
	float ring_fil = hs_ring_filament(ang, disc_t, px_norm, false);
	if (b_norm > 1.01 && b_norm < w_out + 0.15) {
		float arc_env = smoothstep(1.01, 1.05, b_norm) * (1.0 - smoothstep(w_out - 0.10, w_out + 0.04, b_norm));
		float u_arc = clamp((b_norm - 1.02) / max(w_out - 1.02, 0.05), 0.0, 1.0);
		vec3 ac = hs_blackbody_color(u_arc) * mix(1.15, 0.18, u_arc);
		ac = hs_apply_doppler(ac, dop_x, hs_doppler);
		float arc_w = arc_env * pow(across, 0.72) * mix(0.75, 1.0, up) * 0.78 * hs_gain;
		if (crown_upper) {
			vec2 crown = hs_sky_crown_profile(hs_stage, b_norm, dop_x, elev, ring_fil);
			acc += trans * hs_sky_crown_color(hs_stage, ac * (0.78 * hs_gain), b_norm, crown, false);
			trans *= (1.0 - clamp(crown.x * 0.55 * hs_gain, 0.0, 0.85));
		} else {
			acc += trans * ac * arc_w;
			trans *= (1.0 - clamp(arc_w * 0.65, 0.0, 0.85));
		}
	}

	// Back half of equatorial disc
	if (!is_front && r_eq > 1.05 && r_eq < r_outer_norm) {
		vec3 de; float da;
		hs_eval_disc_sample(r_eq, 1.05, r_outer_norm, atan(eq.y, eq.x), dop_x, 1.0 - sin_t, disc_t, 0, 0.0, de, da);
		acc += trans * de;
		trans *= (1.0 - da);
	}

	// Razor photon ring
	float rw = max(px_norm * 0.55, 0.0032);
	float ring = hs_photon_ring_profile(b_norm - 1.015, rw, max(rw * 4.0, 0.06));
	ring *= smoothstep(1.0, 1.0 + px_norm * 0.5, b_norm) * hs_ring_structure(ring_fil);
	float ring_dop = 0.70 + 0.50 * hs_doppler * dop_x;
	vec3 ring_col = mix(vec3(1.0, 0.88, 0.66), vec3(1.0, 0.96, 0.90), clamp(dop_x * 0.5 + 0.5, 0.0, 1.0));
	// Front disc naturally occludes the ring where dense; shadow never hides the ring outside 1.0
	float ring_vis = mix(1.0, trans, step(0.0, -q.y) * (1.0 - smoothstep(1.02, 1.15, r_eq)));
	acc += ring_col * ring * hs_ring_peak * ring_dop * hs_gain * clamp(ring_vis + (1.0 - sh_mask) * 0.45, 0.0, 1.0);

	// Restrained cubemap cap so V2 hull reflections get a crisp warm glint without browning Eclipse hulls
	if (for_cubemap) {
		acc = min(acc * 0.48, vec3(2.2));
	}
	sun_col_out = acc;
	bg_trans_out = clamp(trans, 0.0, 1.0);
}

// High/Max cone-culled Schwarzschild null geodesic march (r_s = 1.0, b_crit = 2.59807621).
void hs_eval_geodesic(vec2 q, float theta_shadow, float spx, float disc_t,
		out vec3 sun_col_out, out float bg_trans_out) {
	const float B_CRIT = 2.59807621;
	vec2 b_vec = (q / max(theta_shadow, 1e-5)) * B_CRIT;
	float b = length(b_vec);
	float px_b = (spx / max(theta_shadow, 1e-5)) * B_CRIT;
	// Near the critical ray, adjacent screen pixels separate faster on the disc.
	float disc_px = px_b * (1.0 + 0.65 * (1.0 - smoothstep(0.0, 0.65, abs(b - B_CRIT))));
	float dop_dir_x = b_vec.x / max(b, 1e-5);

	// Disc geometry in Schwarzschild units (r_s = 1.0):
	// Inner edge hugs tightly outside photon sphere; outer edge scales by stage hs_r_out.
	float r_isco = 1.85;
	float r_disc_outer = B_CRIT * hs_r_out * 0.96;

	// Start parallel ray from far behind at z = -18.0 toward +z
	float r_cam = max(18.0, r_disc_outer * 1.45);
	vec3 pos = vec3(b_vec.x, b_vec.y, -r_cam);
	vec3 vel = vec3(0.0, 0.0, 1.0);
	float h2 = b * b;

	// The eye is at -z. This sign puts the near disc below centre like the analytic view.
	float ct = cos(hs_tilt);
	float st = sin(hs_tilt);
	vec3 disc_n = vec3(0.0, ct, -st);
	vec3 disc_u = vec3(1.0, 0.0, 0.0);
	vec3 disc_v = vec3(0.0, st, ct);
	float axial_impact = b_vec.x * ct;

	vec3 acc = vec3(0.0);
	float trans = 1.0;
	float y_prev = dot(pos, disc_n);
	float front_occlude = 1.0;
	float ring_fil = hs_ring_filament(b > 1e-5 ? atan(q.y, q.x) : 0.0, disc_t, px_b / B_CRIT, true);

	// 28 adaptive velocity-Verlet / midpoint steps through the gravitational potential
	int march_steps = hs_fine_march ? 36 : 28;
	for (int step_i = 0; step_i < march_steps; step_i++) {
		float r2 = dot(pos, pos);
		float r = sqrt(r2);
		if (r < 1.06) {
			break;
		}
		if (step_i > 6 && r > r_cam * 1.15 && dot(pos, vel) > 0.0) {
			break;
		}
		// Adaptive step: fine near photon sphere (r ~ 1.5..4), fast far out
		float ds = hs_fine_march ? clamp(r * 0.13, 0.06, 2.2) : clamp(r * 0.18, 0.09, 2.35);
		// Exact Schwarzschild null geodesic acceleration: a = -1.5 * h^2 * pos / r^5
		vec3 a0 = -1.5 * h2 * pos / (r2 * r2 * r);
		// Do not normalize derivatives of the affine ray coordinate. Doing so forces
		// unit speed at periapsis, overbends marginal rays and leaves a gap by the ring.
		vec3 vel_mid = vel + a0 * (0.5 * ds);
		vec3 pos_next = pos + vel_mid * ds;
		float r2_n = dot(pos_next, pos_next);
		float r_n = sqrt(r2_n);
		vec3 a1 = -1.5 * h2 * pos_next / max(r2_n * r2_n * r_n, 1e-4);
		vec3 vel_next = vel + 0.5 * (a0 + a1) * ds;

		float y_curr = dot(pos_next, disc_n);
		// Exact plane crossing test: detects front disc, upper lensed far-side arch, and lower secondary arch
		if (y_prev * y_curr <= 0.0 && trans > 0.01) {
			float frac = abs(y_prev) / max(abs(y_prev) + abs(y_curr), 1e-6);
			vec3 p_hit = mix(pos, pos_next, frac);
			float r_hit = length(p_hit);
			if (r_hit >= r_isco && r_hit <= r_disc_outer) {
				float u_h = dot(p_hit, disc_u);
				float v_h = dot(p_hit, disc_v);
				float phi_h = atan(v_h, u_h);
				float dop = hs_disc_los_speed(axial_impact, r_hit);
				float graz = 1.0 - clamp(abs(dot(disc_n, vel_mid)) * inversesqrt(max(dot(vel_mid, vel_mid), 1e-5)), 0.0, 1.0);
				vec3 de; float da;
				hs_eval_disc_sample(r_hit, r_isco, r_disc_outer, phi_h, dop, graz, disc_t, hs_quality, disc_px, de, da);
				if (hs_crown && p_hit.z >= 0.0 && b_vec.y > 0.0) {
					float flat_r = length(vec2(b_vec.x * 0.85, b_vec.y / max(st, 0.12))) / (B_CRIT * hs_r_out);
					float arch_blend = smoothstep(0.88, 1.10, flat_r);
					if (arch_blend > 0.001) {
						float b_norm = b / B_CRIT;
						float elev = b_vec.y / max(b, 1e-5);
						vec2 crown = hs_sky_crown_profile(hs_stage, b_norm, dop_dir_x, elev, ring_fil);
						de = mix(de, hs_sky_crown_color(hs_stage, de, b_norm, crown, true), arch_blend);
						da = mix(da, clamp(da * min(crown.x, 1.35), 0.0, 0.96), arch_blend);
					}
				}
				acc += trans * de;
				trans *= (1.0 - da);
				if (p_hit.z < 0.0) {
					front_occlude *= (1.0 - da);
				}
			}
		}

		pos = pos_next;
		vel = vel_next;
		y_prev = y_curr;
	}

	// A soft optical falloff at the rim, while the deep shadow stays opaque.
	float shadow_width = max(px_b * 1.45, B_CRIT * 0.012);
	float shadow_aa = smoothstep(B_CRIT - shadow_width, B_CRIT + shadow_width, b);
	// Only the pixel-antialiased event horizon, not a discrete march result,
	// can extinguish the background outside a disc crossing.
	float bg_t = trans * shadow_aa;

	// Razor-sharp viewport-pixel-antialiased photon ring hugging B_CRIT (behind the front equatorial disc!)
	float rw = max(px_b * 0.55, B_CRIT * 0.0032);
	float rh = max(px_b * 3.5, B_CRIT * 0.047);
	float ring = hs_photon_ring_profile(b - B_CRIT * 1.013, rw, rh);
	ring *= smoothstep(B_CRIT - 0.20 * rw, B_CRIT + 0.65 * rw, b) * hs_ring_structure(ring_fil);
	float ring_dop = 0.75 + 0.66 * hs_doppler * dop_dir_x;
	vec3 ring_col = mix(vec3(1.0, 0.87, 0.64), vec3(1.0, 0.97, 0.91), clamp(dop_dir_x * 0.5 + 0.5, 0.0, 1.0));
	// Bloom discipline: tiny 1.5 px peak crosses glow threshold cleanly without screen wash
	acc += ring_col * ring * hs_ring_peak * ring_dop * hs_gain * front_occlude * 0.75;

	// Clear the integration cutoff even where a grazing ray finds the last disc crossing.
	float r_cone_norm = length(q) / hs_cone_extent();
	float outer_fade = 1.0 - smoothstep(0.49, HS_OUTER_FADE_END, r_cone_norm);
	sun_col_out = acc * outer_fade;
	bg_trans_out = mix(1.0, clamp(bg_t, 0.0, 1.0), outer_fade);
}
"""
