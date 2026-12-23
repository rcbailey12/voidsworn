shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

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
