extends RefCounted
# Shaders for the battle world (G4): the dead star (black hole with lensing and an accretion disc), faceted asteroids,
# the per-battle nebula sky and the backdrop planet.

const HASH_SCALE := "0.1031"
const HASH_BIAS := "31.32"
const NOISE_HASH := """
float wh21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float wvn(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	ivec2 ic = ivec2(i);   // whole-number corners, as wvn3 below (issue 1939)
	return mix(mix(wh21(vec2(ic)), wh21(vec2(ic + ivec2(1, 0))), f.x), mix(wh21(vec2(ic + ivec2(0, 1))), wh21(vec2(ic + ivec2(1, 1))), f.x), f.y);
}
float wfbm(vec2 p) { float a = 0.5; float s = 0.0; for (int k = 0; k < 5; k++) { s += a * wvn(p); p = p * 2.03 + vec2(1.7, 9.2); a *= 0.5; } return s; }
// r6: Hoskins' hash13 (the old product hash drew diagonal lattice lines once a shader amplified the noise)
float wh31(vec3 p) {
	p = fract(p * """ + HASH_SCALE + """);
	p += dot(p, p.zyx + """ + HASH_BIAS + """);
	return fract((p.x + p.y) * p.z);
}
"""
const NOISE_CELL := """
float wvn3(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
"""
# Issue 1939 (Neon, PR 1979 review): on the RTX 5080 the compiler folded "i + offset" into the hash's multiply (one fused
# multiply-add), so a lattice corner hashed from the cell on one side came out a hair different from the same corner
# hashed from the other side; the hash amplifies that ten thousand times and wrapped it, cutting straight seams and
# triangles through clouds, coasts and ash. Each corner is now added up in whole numbers and only then turned into a
# float, so both sides hash exactly the same value. The noise itself is unchanged.
const NOISE_INTERPOLATE := """
	ivec3 ic = ivec3(i);
	return mix(mix(mix(wh31(vec3(ic)), wh31(vec3(ic + ivec3(1, 0, 0))), f.x), mix(wh31(vec3(ic + ivec3(0, 1, 0))), wh31(vec3(ic + ivec3(1, 1, 0))), f.x), f.y),
		mix(mix(wh31(vec3(ic + ivec3(0, 0, 1))), wh31(vec3(ic + ivec3(1, 0, 1))), f.x), mix(wh31(vec3(ic + ivec3(0, 1, 1))), wh31(vec3(ic + ivec3(1, 1, 1))), f.x), f.y), f.z);
}
float wfbm3(vec3 p) { float a = 0.5; float s = 0.0; for (int k = 0; k < 5; k++) { s += a * wvn3(p); p = p * 2.03 + 3.1; a *= 0.5; } return s; }
"""
const NOISE := NOISE_HASH + NOISE_CELL + NOISE_INTERPOLATE

# Issue 3217: noise round the dead star's disc, haze and lensed arcs. atan() jumps by a full turn along one radius, so flat
# noise fed the angle drew a straight radial seam there (Neon, look_3068r2). This samples 3D noise on a circle, which
# closes on itself: k is the old angle multiplier (features per radian), and the old log(r) spiral term goes into the
# angle divided by k, so the swirl keeps its size and wind.
const RING_NOISE := """
// Colour the shared thermal ramp after Doppler so both sides of the remnant stay cool.
uniform bool remnant = false;
vec3 plasma_color(vec3 c) {
	return remnant ? vec3(0.30 * c.r + 0.33 * c.b, 0.82 * c.g, 1.16 * c.r) : c;
}
// Issue 4368 (note_036): bounded dual-phase periodic flow for dead-star accretion disc and haze.
const float DISC_FLOW_PERIOD = 3.14159265359;
const float DISC_FLOW_PHASE_B_PHI = 2.39996323;
float ring_fbm(float ang, float k, float y) { return wfbm3(vec3(cos(ang) * k, sin(ang) * k, y)); }
vec3 disc_flow_phases(float flow_t) {
	float cyc = flow_t / DISC_FLOW_PERIOD;
	float p0 = fract(cyc);
	float p1 = fract(cyc + 0.5);
	float t0 = (p0 - 0.5) * DISC_FLOW_PERIOD;
	float t1 = (p1 - 0.5) * DISC_FLOW_PERIOD;
	float w1 = 0.5 - 0.5 * cos(6.28318530718 * p1);
	return vec3(t0, t1, w1);
}
float ring_fbm_flow(float base_ang, float omega, float flow_t, float k, float y) {
	vec3 ph = disc_flow_phases(flow_t);
	float w1 = ph.z;
	float w0 = 1.0 - w1;
	if (w0 < 0.001) { return ring_fbm(base_ang + ph.y * omega + DISC_FLOW_PHASE_B_PHI, k, y); }
	if (w1 < 0.001) { return ring_fbm(base_ang + ph.x * omega, k, y); }
	float s0 = ring_fbm(base_ang + ph.x * omega, k, y);
	float s1 = ring_fbm(base_ang + ph.y * omega + DISC_FLOW_PHASE_B_PHI, k, y);
	float inv_std = inversesqrt(max(w0 * w0 + w1 * w1, 0.5));
	return clamp(0.5 + (mix(s0, s1, w1) - 0.5) * inv_std, 0.0, 1.0);
}
vec3 apply_outer_cap(vec3 col, float r, vec3 cap, out float fade_out) {
	fade_out = 1.0;
	if (cap.z <= 0.0 || cap.y <= cap.x) { return col; }
	fade_out = 1.0 - smoothstep(cap.x, cap.y, r);
	float enter = cap.x > 0.0 ? smoothstep(max(cap.x - 1.5, 0.0), cap.x, r) : 1.0;
	float peak = max(col.r, max(col.g, col.b));
	return col * mix(1.0, peak > 1e-4 ? min(1.0, cap.z / peak) : 1.0, enter) * fade_out;
}
vec3 apply_rim_cap(vec3 col, float r, float dop, vec4 cap) {
	if (cap.z <= 0.0 || cap.y <= cap.x) { return col; }
	float east = smoothstep(0.15, 0.75, dop);
	float t = smoothstep(cap.x, cap.y, r + east * (cap.y - cap.x) * 0.35);
	float lim = max(mix(cap.z, cap.w, t), 1e-4);
	col *= mix(1.0, mix(0.62, 0.30, east), t);
	float pk = max(col.r, max(col.g, col.b));
	float knee = lim * 0.55;
	if (pk <= knee) { return col; }
	float span = max(lim - knee, 1e-4);
	return col * ((knee + span * ((pk - knee) / (pk - knee + span))) / pk);
}
"""

# Map-only Hollow Sun crown stage profile shared by LENS (High/Max) and map3d_shaders.gd BH_LENSED (Low/Compatibility).
const MAP_CROWN_LIB := """
vec2 hs_map_crown(int st, float u, float side, float elev, float sp) {
	float up_e = smoothstep(0.05, 0.62, elev);
	float dn_e = smoothstep(0.10, 0.72, -elev);
	if (st == 1) {
		float d_hi = (u - 0.10) / 0.10; float d_lo = (u - 0.08) / 0.08;
		return vec2((exp(-d_hi * d_hi) * smoothstep(0.16, 0.76, elev) + exp(-d_lo * d_lo) * dn_e * 0.25) * (0.75 + 0.35 * sp), 0.68);
	}
	if (st == 2) {
		float arch_u = 0.12 + 0.34 * (1.0 - side * side);
		float d_arch = (u - arch_u) / (0.14 + 0.08 * (1.0 - side * side));
		float bent = exp(-d_arch * d_arch) * up_e;
		float d_lo = (u - 0.15) / 0.12;
		return vec2((bent * 1.12 + (1.0 - smoothstep(0.06, arch_u + 0.06, u)) * up_e * 0.30 + exp(-d_lo * d_lo) * dn_e * 0.45) * (0.58 + 0.64 * sp), clamp(bent * 0.32, 0.0, 0.35));
	}
	float d_base = (u - 0.15) / 0.14; float gap_x = (side - 0.04) / 0.22;
	float la = (side + 0.46) / 0.28; float lr = (u - (0.54 + 0.10 * sp)) / 0.20;
	float ra = (side - 0.42) / 0.22; float rr_s = (u - (0.42 + 0.08 * sp)) / 0.16;
	float shoulders = (exp(-la * la - lr * lr) + exp(-ra * ra - rr_s * rr_s) * 1.14) * smoothstep(0.05, 0.45, elev) * (0.48 + 0.88 * sp);
	float d_lo = (u - 0.16) / 0.13;
	float env = (exp(-d_base * d_base) * up_e * (1.0 - 0.44 * exp(-gap_x * gap_x)) + exp(-d_lo * d_lo) * dn_e * 0.56) * (0.55 + 0.70 * sp) + shoulders * 0.95;
	return vec2(env, clamp(shoulders * 0.40, 0.0, 0.55));
}
vec3 hs_map_crown_rgb(int st, vec3 c, float u, float side, float elev, float sp, float band) {
	vec2 crown = hs_map_crown(st, u, side, elev, sp);
	vec3 hot_tint = st == 1 ? vec3(1.0, 0.96, 0.90) * 1.75 : vec3(1.0, 0.88, 0.66) * (1.85 - 0.6 * u);
	vec3 rgb = mix(c, hot_tint, crown.y) * (band * crown.x);
	return rgb * min(1.0, 1.86 / max(max(rgb.r, max(rgb.g, rgb.b)), 1e-4));
}
"""

# High gas uses the same hash at the same lattice corners and the same easing.
# Texture filtering interpolates those corners. Outside the baked region the
# original procedural calculation supplies the field, even at long play times.
const NOISE_LATTICE := NOISE_HASH + """
uniform sampler3D gas_hash_lattice : filter_linear, repeat_disable;
uniform vec3 gas_hash_origin;
""" + NOISE_CELL + """
	vec3 tile = i - gas_hash_origin;
	vec3 size = vec3(textureSize(gas_hash_lattice, 0));
	if (all(greaterThanEqual(tile, vec3(0.0))) && all(lessThan(tile, size - vec3(1.0)))) {
		return textureLod(gas_hash_lattice, (tile + f + vec3(0.5)) / size, 0.0).r;
	}
""" + NOISE_INTERPOLATE

# The accretion disc. Opaque where it is dense (so the lensing pass can bend its far side over the shadow, the way a real
# black hole shows the back of its disc as an arc), cut away where thin. Differential rotation (inner faster), spiral
# turbulence, temperature falling outward (white-blue to orange to deep red), Doppler beaming (the side coming toward
# the camera is brighter and bluer). r_in, r_out in local units of the disc mesh (a flat annulus in xz).
const DISC := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
global uniform float scene_t;
""" + NOISE + """
uniform float r_in = 1.0;
uniform float r_out = 3.0;
uniform float spin = 0.25;
uniform float spin_phase = 0.0;
uniform float use_local_t = 0.0;
uniform float local_t = 0.0;
uniform float gain = 1.0;
uniform vec3 hot = vec3(1.0, 0.92, 0.8);
uniform vec3 warm = vec3(1.0, 0.55, 0.2);
uniform vec3 cool = vec3(0.55, 0.12, 0.04);
uniform float front_only = 0.0;
uniform vec3 hole_center = vec3(0.0);
uniform float inner = 0.0;     // 1: draw only the inner, dense part (the outer part is DISC_SOFT)
uniform vec3 outer_cap = vec3(0.0);
uniform vec4 rim_cap = vec4(0.0);
uniform sampler2D disc_tex : filter_linear_mipmap, repeat_enable;
uniform float has_disc_tex = 0.0;
""" + RING_NOISE + """
varying vec3 vL;
varying vec3 vW;
void vertex() { vL = VERTEX; vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
vec3 disc_tex_phase(float phi, float log_r, float u, float lod, float lod2) {
	float orbit = phi * (1.0 / 6.28318530718);
	vec4 t1 = textureLod(disc_tex, vec2(orbit + log_r * 0.24, u), lod);
	vec2 warp = vec2(t1.g - 0.5, t1.g - t1.a);
	vec4 t2 = textureLod(disc_tex, vec2(orbit + log_r * 0.37 + 0.31, u * 1.4 + 0.17) + warp * vec2(0.035, 0.075), lod2);
	return vec3(clamp(0.02 + 0.92 * mix(t1.g, t2.g, 0.30), 0.0, 1.0),
		clamp(0.18 + 1.05 * mix(t1.r, t2.r, 0.38), 0.0, 1.0),
		smoothstep(0.22, 0.72, t1.b * (0.50 + t2.g * 0.40) + t2.b * 0.46));
}
vec3 disc_tex_flow(vec2 q, float r, float u, float ang, float omega, float flow_t, out float tex_w) {
	tex_w = 0.0;
	if (has_disc_tex < 0.5) { return vec3(0.5, 0.5, 0.0); }
	vec2 rd = q / max(r, 1e-4); vec2 td = vec2(-rd.y, rd.x);
	vec2 inv_s = vec2(1.0 / (6.28318530718 * max(r, 1e-4)), 1.0 / max(r_out - r_in, 1e-4)) * vec2(textureSize(disc_tex, 0));
	vec2 dqx = dFdx(q); vec2 dqy = dFdy(q);
	float fp = max(length(vec2(dot(dqx, td), dot(dqx, rd)) * inv_s), length(vec2(dot(dqy, td), dot(dqy, rd)) * inv_s));
	tex_w = smoothstep(0.95, 2.8, fp);
	if (tex_w < 0.001) { return vec3(0.5, 0.5, 0.0); }
	float log_r = log(max(r / max(r_in, 1e-4), 1.0));
	float lod = log2(max(fp, 1.0)); float lod2 = log2(max(fp * 1.4, 1.0));
	vec3 ph = disc_flow_phases(flow_t);
	if (1.0 - ph.z < 0.001) { return disc_tex_phase(ang + ph.y * omega + DISC_FLOW_PHASE_B_PHI, log_r, u, lod, lod2); }
	if (ph.z < 0.001) { return disc_tex_phase(ang + ph.x * omega, log_r, u, lod, lod2); }
	return mix(disc_tex_phase(ang + ph.x * omega, log_r, u, lod, lod2), disc_tex_phase(ang + ph.y * omega + DISC_FLOW_PHASE_B_PHI, log_r, u, lod, lod2), ph.z);
}
vec3 disc_col(vec2 q, out float dens, out vec3 tex_s, out float tex_w) {
	float r = length(q);
	float u = clamp((r - r_in) / (r_out - r_in), 0.0, 1.0);
	float ang = r > 1e-5 ? atan(q.y, q.x) : 0.0;
	float omega = 1.0 / pow(max(r / r_in, 1.0), 1.5);
	float t = use_local_t > 0.5 ? local_t : scene_t;
	float flow_t = mod(spin_phase + t * spin, 6.28318530718);
	float sp = ring_fbm_flow(ang + log(r) * 2.0, omega, flow_t, 3.0, r * 1.5);
	float sp2 = ring_fbm_flow(ang - log(r) * (4.0 / 7.0), omega, flow_t, 7.0, r * 4.0 + 3.0);
	tex_s = disc_tex_flow(q, r, u, ang, omega, flow_t, tex_w);
	sp = mix(sp, tex_s.x, tex_w * 0.80);
	sp2 = mix(sp2, tex_s.y, tex_w * 0.70);
	dens = smoothstep(0.0, 0.06, u) * (1.0 - smoothstep(0.7, 1.0, u)) * (0.55 + 0.7 * sp) * (0.75 + 0.45 * sp2);
	vec3 c = mix(hot, warm, smoothstep(0.0, 0.3, u));
	c = mix(c, cool, smoothstep(0.3, 1.0, u));
	return c * (2.6 - 2.0 * u);
}
void fragment() {
	vec2 q = vL.xz;
	float dens; vec3 tex_s; float tex_w;
	vec3 c = disc_col(q, dens, tex_s, tex_w);
	// Doppler beaming: the gas moving toward the camera brightens and blues
	vec3 tang = normalize((MODEL_MATRIX * vec4(-q.y, 0.0, q.x, 0.0)).xyz);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	float dop = dot(tang, V);
	c *= 1.0 + 0.85 * dop;
	c = mix(c, c * vec3(0.8, 0.95, 1.25), clamp(dop, 0.0, 1.0) * 0.4);
	if (front_only > 0.5) {
		// the overlay: only the half of the disc between the camera and the hole
		vec3 toHole = hole_center - CAMERA_POSITION_WORLD;
		vec3 toFrag = vW - CAMERA_POSITION_WORLD;
		if (length(toFrag) > length(toHole)) { discard; }
	}
	// r18 (Muse audit B4.5, flat in close-up): fine filaments wound along the flow and dark dust lanes break the disc
	// up, and the gas looks thicker where it is seen edge-on (a slab of glowing gas, not a painted plate)
	float rr = length(q);
	float t = use_local_t > 0.5 ? local_t : scene_t;
	float omega_f = 1.0 / pow(max(rr / r_in, 1.0), 1.5);
	float flow_f = mod(spin_phase + t * spin, 6.28318530718);
	float aa = rr > 1e-5 ? atan(q.y, q.x) : 0.0;
	float fil = mix(ring_fbm_flow(aa + log(rr) * (30.0 / 22.0), omega_f, flow_f, 22.0, rr * 9.0), tex_s.y, tex_w * 0.45);
	float lane = mix(smoothstep(0.62, 0.8, ring_fbm_flow(aa - log(rr) * 2.25, omega_f, flow_f, 4.0, rr * 2.2 + 7.0)), tex_s.z, tex_w * 0.75);
	c *= (0.85 + 0.3 * fil) * (1.0 - 0.5 * lane);
	vec3 Nw = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	float graz = 1.0 - abs(dot(Nw, V));
	c *= 1.0 + 0.6 * graz * graz;
	c = plasma_color(c);
	// F4: the disc in two parts. The inner, dense part is opaque (the lens copies it); the outer, thinning gas is
	// see-through and fades by thinning, not by darkening (r1's opaque fade drew a near-black lip round the disc)
	float u0 = clamp((rr - r_in) / (r_out - r_in), 0.0, 1.0);
	float ramp = smoothstep(0.0, 0.06, u0) * (1.0 - smoothstep(0.7, 1.0, u0));
#ifdef DISC_SOFT
	if (u0 < 0.6) { discard; }
	float body = dens / max(ramp, 1e-3);
	float cap_fade = 1.0;
	ALBEDO = apply_outer_cap(apply_rim_cap(c * body * gain, rr, dop, rim_cap), rr, outer_cap, cap_fade);
	ALPHA = clamp(ramp * smoothstep(0.04, 0.5, body), 0.0, 1.0) * cap_fade;
#else
	if (inner > 0.5 && u0 > 0.64) { discard; }
	if (dens < 0.035) { discard; }
	float cap_fade = 1.0;
	ALBEDO = apply_outer_cap(apply_rim_cap(c * dens * gain, rr, dop, rim_cap), rr, outer_cap, cap_fade);
#endif
}
"""

# F4: the outer, see-through part of the disc (DISC with DISC_SOFT defined)
static func disc_soft() -> String:
	return DISC.replace("render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;",
		"render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;\n#define DISC_SOFT")


# r18: a haze of thinner glowing gas just above and below the disc (two annuli), drawn additively, stronger when seen
# edge-on, turning at its own rate, so the disc has thickness and depth up close.
const DISC_HAZE := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
global uniform float scene_t;
""" + NOISE + """
uniform float r_in = 1.0;
uniform float r_out = 3.0;
uniform float spin = 0.25;
uniform float spin_phase = 0.0;
uniform float use_local_t = 0.0;
uniform float local_t = 0.0;
uniform float gain = 0.35;
uniform float seed = 0.0;
uniform vec3 hot = vec3(1.0, 0.85, 0.65);
""" + RING_NOISE + """
uniform vec3 cool = vec3(0.6, 0.16, 0.05);
uniform vec3 outer_cap = vec3(0.0);
uniform vec4 rim_cap = vec4(0.0);
varying vec3 vL;
varying vec3 vW;
void vertex() { vL = VERTEX; vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 q = vL.xz;
	float r = length(q);
	float u = clamp((r - r_in) / (r_out - r_in), 0.0, 1.0);
	float t = use_local_t > 0.5 ? local_t : scene_t;
	float omega = 1.0 / pow(max(r / r_in, 1.0), 1.5);
	float flow_t = mod((spin_phase + t * spin) * 0.8, 6.28318530718);
	float n = ring_fbm_flow(atan(q.y, q.x) + (log(r) * 5.0 + seed) / 2.5, omega, flow_t, 2.5, r * 1.2 + seed);
	float puff = smoothstep(0.35, 0.8, n);
	float dens = smoothstep(0.0, 0.15, u) * (1.0 - smoothstep(0.5, 1.0, u)) * puff;
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	vec3 Nw = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	float graz = 1.0 - abs(dot(Nw, V));
	vec3 c = mix(hot, cool, smoothstep(0.1, 0.9, u)) * (2.0 - 1.5 * u);
	vec3 tang = normalize((MODEL_MATRIX * vec4(-q.y, 0.0, q.x, 0.0)).xyz);
	c *= 1.0 + 0.6 * dot(tang, V);
	float cap_fade = 1.0;
	ALBEDO = apply_outer_cap(apply_rim_cap(plasma_color(c) * dens * gain * (0.35 + 0.65 * graz), r, dot(tang, V), rim_cap), r, outer_cap, cap_fade);
}
"""

# Gravitational lensing: a camera-facing quad over the hole bends the picture behind it. For a point lens, a ray seen at
# angle theta from the hole comes from beta = theta - thetaE^2 / theta, so the background is pushed outward round the
# Einstein ring and pulled from the far side inside it. Inside the shadow (about 2.6 Schwarzschild radii, projected)
# nothing escapes: black, ringed by the thin bright photon ring.
const LENS := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
global uniform float scene_t;
""" + NOISE + """
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform float r_shadow = 0.12;   // shadow radius as a fraction of the quad's half size
uniform float r_einstein = 0.2;
uniform float photon = 1.0;
uniform vec3 ring_col = vec3(1.0, 0.88, 0.68);
uniform float hull_floor = 1e6;
// the disc (r6, to match G3's map): its world basis (y is its normal), its radii (world units), and the arcs' strength
uniform mat3 disc_basis = mat3(1.0);
uniform float disc_r_mid = 3.0;
uniform float disc_reach = 5.0;
uniform float arc_gain = 0.8;
uniform float spin = 0.35;
uniform float spin_dir = 1.0;
uniform float spin_phase = 0.0;
uniform float use_local_t = 0.0;
uniform float local_t = 0.0;
// issue 3217: the world size of the disc's opaque part (DISC with inner = 1 stops at u = 0.64 of r_in..r_out)
uniform float disc_r_solid = 2.9;
uniform int map_stage = 0;
uniform float calm = 0.0;
uniform bool crown_arch = false;
uniform vec2 crown_caps = vec2(1.65, 2.15);
""" + RING_NOISE + MAP_CROWN_LIB + """
varying vec2 vUv;
varying vec4 vCenterClip;
varying float vHalf;
// Issue 4368 (note_004): evaluate smooth issue 3217 core/disc rim fade along any world ray.
// Uses exact convex distance to the solid disk in a normal-scaled frame (zero division by rdn)
// so grazing pitch sweeps stay globally Lipschitz-continuous down to exact rdn == 0.
vec2 lens_ray_rim(vec3 ray_w, vec3 H, vec3 cam_pos, vec3 Nd, float r_sh_w) {
	float t_c = dot(H - cam_pos, ray_w);
	float d_core = t_c > 0.0 ? length(cam_pos + ray_w * t_c - H) : 1e9;
	float on_core = 1.0 - smoothstep(r_sh_w, r_sh_w * 1.3, d_core);
	float r_fade = max(disc_reach - disc_r_solid, 1e-3);
	float h_fade = max(r_sh_w * 0.20, 1e-3);
	float k_n = max(r_fade / h_fade, 1.0);
	vec3 q0 = cam_pos - H;
	vec3 q0s = q0 + Nd * (dot(q0, Nd) * (k_n - 1.0));
	vec3 ds = ray_w + Nd * (dot(ray_w, Nd) * (k_n - 1.0));
	vec3 dir_s = ds / sqrt(dot(ds, ds));
	float s_c = -dot(q0s, dir_s);
	float d_center_s = length(q0s + dir_s * max(s_c, 0.0));
	float rho = 1e9;
	if (d_center_s < disc_reach) {
		float lo = max(s_c - disc_r_solid, 0.0);
		float hi = max(s_c + disc_r_solid, 0.0);
		for (int i = 0; i < 12; i++) {
			float mid = 0.5 * (lo + hi);
			vec3 q = q0s + dir_s * mid;
			vec3 qp = q - Nd * dot(q, Nd);
			float rp = length(qp);
			vec3 x = rp > disc_r_solid ? qp * (disc_r_solid / rp) : qp;
			if (dot(q - x, dir_s) < 0.0) { lo = mid; } else { hi = mid; }
		}
		float sm = 0.5 * (lo + hi);
		vec3 qm = q0s + dir_s * sm;
		vec3 qpm = qm - Nd * dot(qm, Nd);
		float rpm = length(qpm);
		vec3 xm = rpm > disc_r_solid ? qpm * (disc_r_solid / rpm) : qpm;
		rho = disc_r_solid + length(qm - xm);
	}
	float on_disc = 1.0 - smoothstep(disc_r_solid, disc_reach, rho);
	return vec2(on_disc, on_core);
}
// Issue 4368 (note_004): return 1.0 unconditionally for near taps (foreground hulls, rocks, opaque
// core/disc) and smooth per-tap rim fade for far taps so depth flips at rho == disc_r_solid stay C0-smooth.
float lens_tap_w(vec2 tuv, float tap_depth, vec3 H, vec3 cam_pos, vec3 Nd, float z_cut,
		float r_sh_w, mat4 inv_proj, mat4 inv_view) {
	vec4 vsrc = inv_proj * vec4(tuv * 2.0 - 1.0, tap_depth, 1.0);
	float tap_z = -vsrc.z / vsrc.w;
	// A ship across the board can also be beyond the far edge of the disc.
	if (tap_z < z_cut || tap_depth > 0.0) { return 1.0; }
	vec4 vray = inv_proj * vec4(tuv * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray_w = normalize(mat3(inv_view) * (vray.xyz / vray.w));
	vec2 tap_rim = lens_ray_rim(ray_w, H, cam_pos, Nd, r_sh_w);
	return max(tap_rim.x, tap_rim.y);
}
// A rejected hull tap used to reveal the *destination* sky, cutting a second,
// ship-shaped hole in the bent nebula. Estimate the hidden source sky from
// the closest clear texel on each side. Reverse Z clears the sky to zero.
vec4 lens_sky_side(ivec2 src, ivec2 step_px, ivec2 size_px) {
	for (int dist = 2; dist <= 162; dist *= 3) {
		ivec2 p = src + step_px * dist;
		if (any(lessThan(p, ivec2(0))) || any(greaterThanEqual(p, size_px))) { break; }
		if (texelFetch(depth_tex, p, 0).r == 0.0) {
			return vec4(texelFetch(screen_tex, p, 0).rgb, 1.0) / float(dist);
		}
	}
	return vec4(0.0);
}
void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float half_size = length(MODEL_MATRIX[0].xyz);
	vec4 vp = VIEW_MATRIX * vec4(c, 1.0);
	vp.xy += VERTEX.xy * half_size * 2.0;
	POSITION = PROJECTION_MATRIX * vp;
	vCenterClip = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(c, 1.0));
	vUv = VERTEX.xy * 2.0;
	vHalf = half_size;
}
void fragment() {
	float r = length(vUv);
	if (r > 1.0) { discard; }
	vec2 cs = vCenterClip.xy / vCenterClip.w * 0.5 + 0.5;
	vec2 d = SCREEN_UV - cs;
	// screen offset per unit of r (the quad's half size projected)
	float k = length(d) / max(r, 1e-4);
	vec2 dir = r > 1e-4 ? d / length(d) : vec2(0.0);
	float th = r;
	float re2 = r_einstein * r_einstein;
	float beta = th - re2 / max(th, 1e-3);
	// fade the bending out toward the quad edge so there is no seam
	float edge = 1.0 - smoothstep(0.6, 1.0, r);   // issue 3217: rising edges only (GLSL leaves edge0 >= edge1 undefined)
	// F4 r8: and as the camera comes near the hole (zoomed in on a ship beside it): within about three shadow radii the
	// bent picture sampled the disc itself and folded it into hard-edged slabs; up close the plain view is cleaner
	float cam_d = length(CAMERA_POSITION_WORLD - (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz);
	float r_sh_w = r_shadow * vHalf;
	edge *= smoothstep(3.6 * r_sh_w, 5.0 * r_sh_w, cam_d);
	float b = mix(th, beta, edge);
	vec2 suv = cs + dir * b * k;
	// issue 3136 r2 / 3217 r2: a hole off screen bends toward pixels that do not exist. The bent picture fades to the plain
	// one before its borrowed pixel leaves the screen (in plain_w below), so the edge row is never smeared down the sky.
	// Sliding the sample point back instead (r1) crushed a band of sky into a vertical curtain with squeezed rocks (Neon).
	vec2 out_uv = max(-suv, suv - 1.0);
	float off_screen = smoothstep(-0.08, 0.0, max(out_uv.x, out_uv.y));
	suv = clamp(suv, vec2(0.0), vec2(1.0));
	// only the far background is bent: a source pixel nearer than the far edge of the disc (a ship, the disc itself) is
	// not used, so nothing in front of the hole moves and the disc is never folded into fragments (r6: r4's g01 showed
	// torn copies of the disc round the shadow); its lensed image is drawn below instead, as arcs over and under the shadow
	vec3 H = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float hole_z = -(VIEW_MATRIX * vec4(H, 1.0)).z;
	// F4 r8: nor is a pixel that is itself near (a rock or ship beside or in front of the hole): it was overwritten by bent
	// sky whenever its borrowed pixel was far, which sliced the rocks round the dead star in half
	float dcur = texture(depth_tex, SCREEN_UV).r;
	vec4 vcur = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dcur, 1.0);
	float cur_z = -vcur.z / vcur.w;
	// A shallow view can put the billboard in front of a ship on the far rim.
	if (dcur > 0.0 && (INV_VIEW_MATRIX * vcur).y > hull_floor * vcur.w) { discard; }
	bool near_px = cur_z < hole_z + disc_reach || dcur > 0.0;
	// issue 3217: the disc itself is found from its plane, not its depth, so the bend fades out smoothly toward the disc
	// (a depth test flipped at the disc's ragged edge and drew a dotted line across the bent stars, with smeared stars on
	// one side and still ones on the other). The depth test stays for other near things (ships, rocks), which sit outside
	// the disc's opaque part on the plane.
	vec4 vray = INV_PROJECTION_MATRIX * vec4(suv * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray_w = normalize(mat3(INV_VIEW_MATRIX) * (vray.xyz / vray.w));
	vec3 Nd = normalize(disc_basis[1]);
	vec2 center_rim = lens_ray_rim(ray_w, H, CAMERA_POSITION_WORLD, Nd, r_sh_w);
	float on_disc = center_rim.x;
	float on_core = center_rim.y;
	// Issue 4368 (note_004): substitute plain color per bilinear tap for any near texel (tap_z < z_cut)
	// and fade far taps smoothly toward plain along each tap's own rim so foreground hulls contribute 0%
	// (single-sample depth) and grazing disc/core boundaries stay C0-smooth without single-step jumps.
	vec3 plain = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	vec2 tex_size = max(vec2(textureSize(depth_tex, 0)), vec2(1.0));
	vec2 fc = suv * tex_size - vec2(0.5);
	vec2 base_i = floor(fc);
	vec2 frac_f = fract(fc);
	vec2 max_i = tex_size - vec2(1.0);
	vec2 uv00 = (clamp(base_i, vec2(0.0), max_i) + vec2(0.5)) / tex_size;
	vec2 uv10 = (clamp(base_i + vec2(1.0, 0.0), vec2(0.0), max_i) + vec2(0.5)) / tex_size;
	vec2 uv01 = (clamp(base_i + vec2(0.0, 1.0), vec2(0.0), max_i) + vec2(0.5)) / tex_size;
	vec2 uv11 = (clamp(base_i + vec2(1.0, 1.0), vec2(0.0), max_i) + vec2(0.5)) / tex_size;
	float z_cut = hole_z + disc_reach;
	float tw00 = lens_tap_w(uv00, texture(depth_tex, uv00).r, H, CAMERA_POSITION_WORLD, Nd, z_cut, r_sh_w, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	float tw10 = lens_tap_w(uv10, texture(depth_tex, uv10).r, H, CAMERA_POSITION_WORLD, Nd, z_cut, r_sh_w, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	float tw01 = lens_tap_w(uv01, texture(depth_tex, uv01).r, H, CAMERA_POSITION_WORLD, Nd, z_cut, r_sh_w, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	float tw11 = lens_tap_w(uv11, texture(depth_tex, uv11).r, H, CAMERA_POSITION_WORLD, Nd, z_cut, r_sh_w, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	vec3 c00 = tw00 >= 1.0 ? plain : mix(textureLod(screen_tex, uv00, 0.0).rgb, plain, tw00);
	vec3 c10 = tw10 >= 1.0 ? plain : mix(textureLod(screen_tex, uv10, 0.0).rgb, plain, tw10);
	vec3 c01 = tw01 >= 1.0 ? plain : mix(textureLod(screen_tex, uv01, 0.0).rgb, plain, tw01);
	vec3 c11 = tw11 >= 1.0 ? plain : mix(textureLod(screen_tex, uv11, 0.0).rgb, plain, tw11);
	float w00 = (1.0 - frac_f.x) * (1.0 - frac_f.y);
	float w10 = frac_f.x * (1.0 - frac_f.y);
	float w01 = (1.0 - frac_f.x) * frac_f.y;
	float w11 = frac_f.x * frac_f.y;
	vec3 bent = c00 * w00 + c10 * w10 + c01 * w01 + c11 * w11;
	// the two pictures are blended, not the sample points: sliding the sample point across the sky drew radial streaks
	float plain_w = near_px ? 1.0 : max(max(on_disc, on_core), off_screen);
	// Only repair fully rejected taps. Keep the analytic disc/core rim fade,
	// edge blend and the other bilinear samples at their original weights.
	float missing = dot(step(vec4(1.0), vec4(tw00, tw10, tw01, tw11)), vec4(w00, w10, w01, w11));
	if (plain_w < 1.0 && missing > 0.0 && edge > 0.0) {
		ivec2 src = ivec2(suv * tex_size);
		ivec2 dims = ivec2(tex_size);
		vec4 sky = lens_sky_side(src, ivec2(1, 0), dims) + lens_sky_side(src, ivec2(-1, 0), dims)
				+ lens_sky_side(src, ivec2(0, 1), dims) + lens_sky_side(src, ivec2(0, -1), dims);
		if (sky.a > 0.0) { bent += (sky.rgb / sky.a - plain) * missing; }
	}
	// whatever stands in front of the hole hides its shadow, ring and lensed arcs (a ship crossing the dead star)
	float front = 1.0 - smoothstep(hole_z - r_sh_w * 1.6, hole_z - r_sh_w * 1.1, cur_z);
	vec3 col = mix(bent, plain, plain_w);
	// a little extra brightening near the Einstein ring (lensing magnifies)
	float me = (th - r_einstein) / (r_einstein * 0.35);   // signed: squared by hand, pow() is undefined for a negative base
	float mag = 1.0 + 0.6 * exp(-me * me) * edge * (near_px ? 0.0 : 1.0);
	col *= mag;
	// the disc's far side, lensed: a broad arc over the shadow and a thin secondary arc under it (the same recipe as
	// G3's map, BH_LENSED), with Doppler beaming (the side turning toward the camera brighter and bluer)
	vec3 N = normalize(disc_basis[1]);
	vec3 Vd = normalize(H - CAMERA_POSITION_WORLD);
	vec3 fdir = Vd - N * dot(Vd, N);
	fdir = length(fdir) > 1e-4 ? normalize(fdir) : vec3(0.0, 0.0, 1.0);
	// issue 4282: looking straight down the disc's axis has no long axis (a zero cross product, NaN into the glow), so the
	// disc's own x axis stands in: it always lies in the disc's plane
	vec3 A = cross(N, Vd);
	A = length(A) > 1e-4 ? normalize(A) : normalize(disc_basis[0]);
	vec2 hv = (VIEW_MATRIX * vec4(H, 1.0)).xy;
	vec2 up2 = normalize((VIEW_MATRIX * vec4(H + fdir * disc_r_mid, 1.0)).xy - hv + vec2(0.0, 1e-5));
	vec2 ax2 = normalize((VIEW_MATRIX * vec4(H + A * disc_r_mid, 1.0)).xy - hv + vec2(1e-5, 0.0));
	vec2 pd = r > 1e-4 ? vUv / r : vec2(0.0, 1.0);
	float ts = th / max(r_shadow, 1e-4);         // in shadow radii
	float across = abs(pd.x * ax2.y - pd.y * ax2.x);
	// F4: a smooth change from the upper arc to the lower one (a hard step drew a seam at top-dead-centre, Argon 4.1)
	vec2 arch_up = map_stage > 0 ? vec2(ax2.y, -ax2.x) : up2;
	float up = smoothstep(-0.35, 0.35, dot(pd, arch_up));
	vec2 crown_up = crown_arch ? vec2(ax2.y, -ax2.x) : arch_up;
	float up_w = crown_arch ? smoothstep(-0.35, 0.35, dot(pd, crown_up)) : up;
	float w_out = mix(1.4, 1.62, up_w);
	float band = smoothstep(1.035, 1.07, ts) * (1.0 - smoothstep(w_out - 0.12, w_out, ts));
	float u = clamp((ts - 1.05) / (w_out - 1.05), 0.0, 1.0);
	float ang = atan(pd.y, pd.x);
	float t = use_local_t > 0.5 ? local_t : scene_t;
	float arc_ang = mod((spin_phase + t * spin) * (8.0 / 12.0), 6.28318530718);
	float sp = ring_fbm(ang + arc_ang + log(max(ts, 1.0)) * (8.0 / 12.0), 12.0, ts * 7.0);
	vec3 c = mix(vec3(1.0, 0.92, 0.8), vec3(1.0, 0.55, 0.2), smoothstep(0.0, 0.35, u));
	c = mix(c, vec3(0.55, 0.12, 0.04), smoothstep(0.35, 1.0, u)) * (2.2 - 1.6 * u);
	float arc = band * pow(across, 0.7) * (0.55 + 0.7 * sp) * mix(0.8, 1.0, up_w);
	// which end of the long axis turns toward the camera
	vec3 endp = H + A * disc_r_mid;
	vec3 qE = transpose(disc_basis) * (endp - H);
	vec3 tW = disc_basis * vec3(-qE.z, 0.0, qE.x);
	// Keep orbital Doppler direction independent of Reduce Motion pause (spin == 0.0).
	float dir_s = abs(spin) > 1e-6 ? (spin < 0.0 ? -1.0 : 1.0) : (spin_dir < 0.0 ? -1.0 : 1.0);
	float dopR = dot(normalize(tW), normalize(CAMERA_POSITION_WORLD - endp)) * dir_s;
	float beam = clamp(dopR * 2.0, -1.0, 1.0) * dot(pd, ax2);
	c *= 1.0 + 0.45 * beam;
	c = mix(c, c * vec3(0.85, 0.97, 1.2), clamp(beam, 0.0, 1.0) * 0.35);
	c = mix(c, c * vec3(1.1, 0.8, 0.65), clamp(-beam, 0.0, 1.0) * 0.35);
	vec3 arc_col = plasma_color(c) * arc * arc_gain;
	if (map_stage > 0) {
		float side_s = clamp(dot(pd, ax2), -1.0, 1.0) * (dopR < 0.0 ? -1.0 : 1.0);
		arc_col = plasma_color(hs_map_crown_rgb(map_stage, c, u, side_s, clamp(dot(pd, arch_up), -1.0, 1.0), sp, band)) * arc_gain;
	} else if (crown_arch) {
		float side_s = clamp(dot(pd, ax2), -1.0, 1.0) * (dopR < 0.0 ? -1.0 : 1.0);
		arc_col = plasma_color(hs_map_crown_rgb(3, c, u, side_s, clamp(dot(pd, crown_up), -1.0, 1.0), sp, band)) * arc_gain;
	}
	// the shadow and the photon ring: thin, sharp, hugging the shadow, a little brighter on the approaching side
	float sh = 1.0 - smoothstep(0.98, 1.02, ts);
	float r1 = (ts - 1.02) / 0.011;   // signed: squared by hand, never pow()
	float r2 = (ts - 1.06) / 0.05;
	float ring = (exp(-r1 * r1) * 3.2 * (1.0 + 0.25 * beam) + exp(-r2 * r2) * 0.35) * photon;
	float breath = calm > 0.5 ? 0.95 : (0.95 + 0.05 * sin(t * 0.7));
	vec3 arc_rgb = arc_col * breath; vec3 ring_rgb = ring_col * ring * breath;
	if (crown_arch) {
		float px_ts = max(length(vec2(dFdx(ts), dFdy(ts))), 1e-5);
		float rc = (ts - 1.031) / max(px_ts, 0.004);
		ring_rgb += ring_col * (exp(-rc * rc) * 0.38 * smoothstep(1.5, 2.2, 0.011 / px_ts) * photon * breath);
		arc_rgb *= min(1.0, crown_caps.x / max(max(arc_rgb.r, max(arc_rgb.g, arc_rgb.b)), 1e-4));
		ring_rgb *= min(1.0, crown_caps.y / max(max(ring_rgb.r, max(ring_rgb.g, ring_rgb.b)), 1e-4));
	}
	vec3 lensed = mix(col, vec3(0.0), sh) + arc_rgb + ring_rgb;
	col = mix(lensed, col, front);
	ALBEDO = col;
	// issue 3217: fade out well inside the quad (r = 1 is its inscribed circle) so no edge of it can show
	ALPHA = 1.0 - smoothstep(0.7, 1.0, r);
}
"""

# Asteroid rock (r8, matching G3's campaign map rocks, map3d_shaders.gd ROCK_HI): strata and dust from 3D noise, fine
# grit and pitting in the lighting (a bump from the same noise), darker dusty crater floors and brighter worn rims (the
# mesh's COLOR.r and .g), albedo and roughness varied across the body, and a warm rim from the dead star's disc when the
# board has one (rim_pos, its world position; rim_k 0 without it). kind: 0 stone, 1 ice, 2 iron, 3 carbon, 4 crystal.
const ROCK := """
shader_type spatial;
render_mode cull_back;
""" + NOISE + """
uniform vec3 base = vec3(0.3, 0.28, 0.26);
uniform int kind = 0;
uniform float seed = 0.0;
uniform float q = 1.0;
uniform vec3 rim_pos = vec3(0.0);
uniform vec3 rim_col = vec3(1.0, 0.6, 0.3);
uniform float rim_k = 0.0;
varying vec3 vL;
varying vec3 vW;
varying vec2 vC;
void vertex() { vL = VERTEX; vC = COLOR.rg; vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
vec3 bump_normal(vec3 n, vec3 pos, float h, float k) {
	vec3 dpdx = dFdx(pos); vec3 dpdy = dFdy(pos);
	float dhx = dFdx(h); float dhy = dFdy(h);
	vec3 r1 = cross(dpdy, n); vec3 r2 = cross(n, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dhx * r1 + dhy * r2);
	vec3 v = abs(det) * n - grad * k;
	return dot(v, v) > 1e-20 ? normalize(v) : n;   // an edge-on face (det 0) keeps its normal, never NaN into the glow (issue 4282)
}
void fragment() {
	vec3 p = vL * 1.3 + seed;
	float dust = wfbm3(p * 2.6);
	float grit = wfbm3(p * 8.0 + 5.0);
	float strata = 0.5 + 0.5 * sin(vL.y * 9.0 + wfbm3(p * 1.5) * 6.0);
	float crater = vC.x;
	float rimw = vC.y;
	vec3 a = base * (0.7 + 0.45 * dust) * (0.86 + 0.2 * strata) * (0.85 + 0.3 * grit);
	// broad patches of lighter and darker regolith across the body
	float patchv = smoothstep(0.35, 0.7, wfbm3(p * 0.8 + 11.0));
	a *= mix(0.8, 1.2, patchv);
	a *= 1.0 - crater * 0.6;
	a *= 1.0 + rimw * 0.25;
	float rough = mix(0.82, 0.95, dust);
	float metal = 0.0;
	if (kind == 0) { a = mix(a, a * vec3(1.08, 0.98, 0.9), strata * 0.5); }
	if (kind == 1) { a = mix(a, vec3(0.7, 0.8, 0.9), smoothstep(0.4, 0.7, dust) * 0.55); rough = mix(0.3, 0.6, crater + grit * 0.4); }
	if (kind == 2) { metal = mix(0.35, 0.75, smoothstep(0.45, 0.7, grit)); rough = mix(0.4, 0.75, dust); a = mix(a, vec3(0.3, 0.2, 0.14), smoothstep(0.55, 0.8, grit) * 0.4); }
	if (kind == 3) { rough = 0.95; a *= mix(0.9, 1.4, smoothstep(0.6, 0.8, grit)); }
	// pitting and grit in the lighting
	float ht = grit * 0.35 + dust * 0.4 - smoothstep(0.6, 0.72, wfbm3(p * 5.0 + 3.0)) * 0.25;
	if (q > 0.5) { ht += wfbm3(p * 22.0) * 0.12; }
	NORMAL = bump_normal(NORMAL, VERTEX, ht, q > 0.5 ? 0.5 : 0.3);
	ALBEDO = a;
	ROUGHNESS = rough;
	METALLIC = metal;
	// crack lines: ice glows faintly cold, crystal veins glow
	float crack = smoothstep(0.95, 0.992, 1.0 - abs(wfbm3(p * 2.2) * 2.0 - 1.0));
	vec3 em = vec3(0.0);
	if (kind == 1) { em = vec3(0.12, 0.3, 0.45) * crack * 0.6; }
	if (kind == 4) { em = vec3(0.2, 0.9, 0.7) * crack * 0.9; }
	// the disc's warm light on the side facing it, strongest at the silhouette (a rim), fading with distance
	if (rim_k > 0.0) {
		vec3 nw = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 L = rim_pos - vW;
		float dl = length(L);
		L /= max(dl, 1e-3);
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
		float face = clamp(dot(nw, L) * 0.8 + 0.2, 0.0, 1.0);
		float fall = 1.0 / (1.0 + dl * dl / 40000.0);
		em += rim_col * rim_k * face * (0.06 + 0.9 * fres) * fall * (0.6 + 0.4 * (1.0 - crater));
	}
	EMISSION = em;
}
"""
