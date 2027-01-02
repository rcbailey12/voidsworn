shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// F1: the plain grid (style 0) fades with distance from the ship that is up, so the board is quiet away from the action
// board look trial: mode 0 today, 1 holo (corner ticks and faint edges near the ship that is up and the cursor, nothing
// far away), 2 ghost (only round the cursor), 3 tactical (the whole grid, even)
uniform int mode = 0;
uniform vec3 focus = vec3(0.0);
uniform vec3 cursor = vec3(100000.0);
uniform float cut_overlay_alpha = 1.0;
uniform float near_r = 70.0;
uniform float far_r = 190.0;
// the gravity well: xyz its centre, w how deep the holo grid dips toward it (0: flat)
uniform vec4 well = vec4(0.0);

uniform sampler2D board_depth : hint_depth_texture, filter_nearest, repeat_disable;
void under_hulls(vec2 screen_uv, mat4 inv_projection, mat4 inv_view) {
	float z = texture(board_depth, screen_uv).r;
	if (z <= 0.000001) { return; }
	vec4 p = inv_projection * vec4(screen_uv * 2.0 - 1.0, z, 1.0);
	vec3 world = (inv_view * vec4(p.xyz / p.w, 1.0)).xyz;
	if (world.y > -20.0) { discard; }
}

// render/line_style.gd (issue 1374, R362): one width, glow and fade for every board line
const float LS_CORE_W = 0.22;
const float LS_CORE_PX = 1.15;
const float LS_CORE_MAX_PX = 3.5;
const float LS_GLOW_W = 1.0;
const float LS_GLOW_K = 0.18;
const float LS_WIDEN_DIM = 0.35;
const float LS_BREATH = 0.18;
// issue 2464: the shared stroke carries the pixel ceiling too (LS_CORE_MAX_PX), so every line drawn through it (move
// rims, paths, terrain and hazard edges, the grid, the drop-line) stays a line up close; a line the ceiling narrows is
// never brightened (ls_dim holds at 1 below CORE_W)
float ls_core_w(float fw) { return min(max(LS_CORE_W, LS_CORE_PX * fw), max(LS_CORE_MAX_PX, LS_CORE_PX) * fw); }
float ls_dim(float w) { return mix(1.0, LS_CORE_W / max(w, LS_CORE_W), LS_WIDEN_DIM); }
// issue 3067 (R554) and issue 3317 Option B: the quiet plain grid with its own pixel floor, ceiling and AA factor
const float LS_GRID_W = 0.15;
const float LS_GRID_PX = 1.05;
const float LS_GRID_MAX_PX = 2.2;
const float LS_AA_K = 0.75;
float ls_grid_w(float fw) { return min(max(LS_GRID_W, LS_GRID_PX * fw), max(LS_GRID_MAX_PX, LS_GRID_PX) * fw); }
float ls_grid_dim(float w) { return mix(1.0, LS_GRID_W / max(w, LS_GRID_W), LS_WIDEN_DIM); }
// issue 2464 (Codex sol round 3): a width is set from the true screen gradient (ls_px: world units per pixel across the
// line, Euclidean), which fwidth overstates by up to 1.41 on a diagonal; fwidth stays for the antialiased edge only
float ls_px(float v) { return max(length(vec2(dFdx(v), dFdy(v))), 0.0001); }
float ls_line2(float d, float px, float fw, float g) {
	float w = ls_core_w(px);
	float aa = min(fw, LS_AA_K * px);
	// Codex sol round 4: the outer fade is centred on the width, so the core still overlaps the glow's start (no dark seam)
	float core = smoothstep(-aa, 0.0, d) * (1.0 - smoothstep(w - 0.5 * aa, w + 0.5 * aa, d));
	float gl = g * LS_GLOW_K * clamp(1.0 - (d - w) / LS_GLOW_W, 0.0, 1.0) * step(w, d);
	return max(core, gl) * ls_dim(w);
}
float ls_line(float d, float fw, float g) { return ls_line2(d, fw, fw, g); }
float ls_breath(vec3 wp, float t) { return 1.0 - LS_BREATH + LS_BREATH * sin(t * 1.3 + wp.x * 0.05 + wp.z * 0.04); }
const vec3 LS_MOVE_RIM = vec3(0.30000001192093, 0.62000000476837, 0.85000002384186);
const vec3 LS_MOVE_RIM_HOT = vec3(0.63999998569489, 0.87999999523163, 1.0);
const vec3 LS_THREAT = vec3(0.94099998474121, 0.91799998283386, 0.87099999189377);
const vec3 LS_BOLT_CORE = vec3(0.68000000715256, 1.24000000953674, 1.41999995708466);
const vec3 LS_BOLT_SKIRT = vec3(0.03999999910593, 0.62000000476837, 1.37999999523163);
const vec3 LS_BOLT_CORONA = vec3(0.18000000715256, 0.56000000238419, 0.95999997854233);

// Issue 5370: dark outer casing for board lines over bright nebula backdrops (blend_mix)
const vec3 LS_CASING_COL = vec3(0.015, 0.022, 0.040);
const float LS_CASING_BAND = 0.22;
const float LS_CASING_ALPHA = 0.72;
const float LS_CASING_MAX_A = 0.82;
vec4 ls_casing_blend(vec3 core_col, float core_cov, float outer_cov, float strength, float cut_alpha) {
	float s = clamp(strength, 0.0, 1.0);
	float a_core = clamp(core_cov * s * cut_alpha, 0.0, 1.0);
	float case_s = clamp(s * LS_CASING_ALPHA + 0.18 * smoothstep(0.05, 0.30, s), 0.0, LS_CASING_MAX_A);
	float a_case = clamp(outer_cov * case_s * cut_alpha, 0.0, 1.0);
	float out_a = a_core + a_case * (1.0 - a_core);
	vec3 out_rgb = (core_col * a_core + LS_CASING_COL * a_case * (1.0 - a_core)) / max(out_a, 0.0001);
	return vec4(out_rgb, out_a);
}

varying vec4 vcol;
varying float style;
varying float shape;
varying vec3 wp;
varying vec2 vuv;
varying vec2 vpos;
void vertex() {
	vcol = COLOR;
	style = INSTANCE_CUSTOM.r;
	shape = INSTANCE_CUSTOM.g;
	vuv = UV;
	if (UV.y > 0.5) {
		vec3 wv = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float dist = length((VIEW_MATRIX * vec4(wv, 1.0)).xyz);
		// Issue 3317 Option B: Vulkan Forward+ PROJECTION_MATRIX[1][1] is negative; abs() keeps the quad inward
		float px_v = 2.0 * dist / (max(abs(PROJECTION_MATRIX[1][1]), 0.0001) * VIEWPORT_SIZE.y);
		float room = clamp(max(ls_core_w(px_v), LS_CORE_PX * px_v) * 3.5 + 0.6, 1.4, 5.5);
		vec2 dir = normalize(VERTEX.xz);
		VERTEX.xz -= dir * (room * 1.1547 - LS_CORE_W);
	}
	vpos = VERTEX.xz;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (well.w > 0.0 && style < 0.5) {
		float dw = distance(wp.xz, well.xz);
		float f = 1.0 - smoothstep(10.0, 105.0, dw);
		float dy = -well.w * f * f;
		VERTEX.y += dy;
		wp.y += dy;
	}
}
void fragment() {
	vec2 q = abs(vpos);
	float d = 8.660254 - max(q.x, 0.5 * q.x + 0.8660254 * q.y);
	float px = ls_px(d);
	float k = 1.0;
	if (style < 0.5) {
		if (mode == 0) {
			k = 1.0 - smoothstep(near_r, far_r, distance(wp.xz, focus.xz));
		} else if (mode == 1) {
			// Look C lights the action cleanly with a tighter 10.1 pool and crisp continuous edges.
			float kf = 1.0 - smoothstep(26.0, 86.0, distance(wp.xz, focus.xz));
			float kc = 1.0 - smoothstep(14.0, 46.0, distance(wp.xz, cursor.xz));
			float e = min(vuv.x, 1.0 - vuv.x);
			float tick = 1.0 - smoothstep(0.07, 0.2, e);
			k = max(kf, 0.95 * kc) * mix(0.72, 1.0, tick);
		} else if (mode == 2) {
			k = (1.0 - smoothstep(9.0, 30.0, distance(wp.xz, cursor.xz))) * 0.9;
		}
		if (k <= 0.0) { discard; }
	}
	under_hulls(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	float w = ls_core_w(px);
	float thin = ls_dim(w);
	float aa = LS_AA_K * px;
	float cov = 0.0;
	float outer = 0.0;
	if (style < 0.5) {
		if (mode != 3) {
			w = ls_grid_w(px);
			thin = ls_grid_dim(w);
		}
		float hw = 0.5 * w;
		float pad = max(hw * LS_CASING_BAND, 0.55 * px);
		cov = 1.0 - smoothstep(max(hw - 0.5 * aa, 0.0), hw + 0.5 * aa, d);
		outer = 1.0 - smoothstep(max(hw + pad - 0.5 * aa, 0.0), hw + pad + 0.5 * aa, d);
	} else {
		// issue 1454 CB-1: in colorblind mode each overlay role also has its own line shape (ring_state's "shape"), so a
		// target never depends on red against ember. 1 corner brackets (target), 2 dashes (in reach from the plan),
		// 3 double line (the hovered hex), 4 heavy dots (danger: your ship in a blast or the ram's victim)
		float lw = w;
		if (shape > 0.5 && shape < 1.5) { lw = w * 2.2; }
		else if (shape > 3.5) { lw = w * 1.8; }
		float pad = max(lw * LS_CASING_BAND, 0.55 * px);
		cov = smoothstep(pad, pad + aa, d) * (1.0 - smoothstep(lw + pad, lw + pad + aa, d));
		outer = smoothstep(0.0, aa, d) * (1.0 - smoothstep(lw + 2.0 * pad, lw + 2.0 * pad + aa, d));
		if (shape > 0.5) {
			float t = vuv.x;
			float fa = max(fwidth(t), 0.0001);
			if (shape < 1.5) {
				float mask = 1.0 - smoothstep(0.26 - fa, 0.26 + fa, min(t, 1.0 - t));
				cov *= mask;
				outer *= mask;
			} else if (shape < 2.5) {
				float f = fract(t * 4.0 + 0.125);
				float mask = 1.0 - smoothstep(0.55 - 4.0 * fa, 0.55 + 4.0 * fa, f);
				cov *= mask;
				outer *= mask;
			} else if (shape < 3.5) {
				float c2 = smoothstep(w * 2.3 + pad, w * 2.3 + pad + aa, d) * (1.0 - smoothstep(w * 3.2 + pad, w * 3.2 + pad + aa, d));
				float o2 = smoothstep(w * 2.3, w * 2.3 + aa, d) * (1.0 - smoothstep(w * 3.2 + 2.0 * pad, w * 3.2 + 2.0 * pad + aa, d));
				cov = max(cov, c2);
				outer = max(outer, o2);
			} else {
				float f = fract(t * 6.0);
				float mask = 1.0 - smoothstep(0.4 - 6.0 * fa, 0.4 + 6.0 * fa, f);
				cov *= mask;
				outer *= mask;
			}
		}
	}
	if (outer <= 0.001) { discard; }
	vec4 out_c = ls_casing_blend(vcol.rgb, cov, outer, vcol.a * k * thin, cut_overlay_alpha);
	if (out_c.a <= 0.001) { discard; }
	ALBEDO = out_c.rgb;
	ALPHA = out_c.a;
}
