shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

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
varying vec2 vp;
varying float style;
varying float band;
varying vec2 wpos;
// Ryan (Nov 20, issue 1359 thread, picked "Only with Z"): the reach hatching covered the whole board and read as random
// far-off grid lines. hatch_hidden 1 (the normal view) draws none; Z and the other looks keep it board-wide.
uniform float hatch_hidden = 0.0;
uniform float cut_overlay_alpha = 1.0;
void vertex() { vcol = COLOR; vp = VERTEX.xz; style = INSTANCE_CUSTOM.r; band = INSTANCE_CUSTOM.g; wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz; }
void fragment() {
	under_hulls(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	// soft inner falloff so a lit hex reads as a glow, not a flat plate
	float r = length(vp) / 10.0;
	float k = mix(0.75, 1.0, smoothstep(0.2, 0.95, r));
	vec3 c = vcol.rgb;
	float a = vcol.a * k;
	if (style > 0.5) {
		// F1: a hex the ship can move to. Terrain tints are flat; a reach hex has a lit inner edge and breathes slowly,
		// so it never reads as terrain (style 2: the hovered or planned hex, brighter and steady)
		vec2 q = abs(vp);
		float d = max(q.x, 0.5 * q.x + 0.8660254 * q.y) / 8.53;
		float hot = style > 1.5 ? 1.0 : 0.0;
		// Every board look: a narrow lit edge and barely tinted space, no scanning blue plate. Issue 1374: the edge is the
		// shared line (render/line_style.gd), a core just inside the hex edge and its glow band inward
		float e = (1.0 - d) * 8.53 - 0.12;
		float px = ls_px(e);
		float fw = max(fwidth(e), 0.0001);
		float rim = ls_line2(e, ls_px(e), fw, 1.0);   // width from the true gradient (2464)
		float w = ls_core_w(px);
		float aa = min(fw, LS_AA_K * px);
		float pad = max(w * LS_CASING_BAND, 0.55 * px);
		float outer = smoothstep(-pad - aa, -pad, e) * (1.0 - smoothstep(w + pad - 0.5 * aa, w + pad + 0.5 * aa, e));
		vec3 rim_col = mix(LS_MOVE_RIM, LS_MOVE_RIM_HOT, hot);
		vec4 cased = ls_casing_blend(rim_col, rim, max(outer, rim), mix(0.24, 0.5, hot), 1.0);
		float fill_a = mix(0.012, 0.032, hot);
		a = cased.a + fill_a * (1.0 - cased.a);
		c = (cased.rgb * cased.a + rim_col * fill_a * (1.0 - cased.a)) / max(a, 0.0001);
	}
	if (band > 0.5) {
		// #271 reach hatching, in the threat colour (bone, issue 271 step 2: not red, which is the Hunter alarm, and not
		// lavender or purple, an AI tell on Ryan's list, R174): how many enemies can bring guns on this hex next turn,
		// carried by the pattern as well as the colour (ui_spec.md 5.2): sparse lines for 1, closer for 2, crossed for 3+.
		// Drawn in board space so the lines run on across hexes.
		// line width: about one pixel at any zoom (screen-space), never thicker than a tenth of the gap between lines
		// R148 (calmer, as the mockup): about three lines across a hex for 1, four for 2 and 3+, and light
		float per = band > 1.5 ? 5.7 : 8.5;
		float d1 = abs(fract((wpos.x + wpos.y) / per) - 0.5) * per;
		float w1 = fwidth(wpos.x + wpos.y);
		float hw1 = min(0.55 * w1, 0.1 * per);
		float l = 1.0 - smoothstep(hw1, hw1 + w1, d1);
		if (band > 2.5) {
			float d2 = abs(fract((wpos.x - wpos.y) / per) - 0.5) * per;
			float w2 = fwidth(wpos.x - wpos.y);
			float hw2 = min(0.55 * w2, 0.1 * per);
			l = max(l, 1.0 - smoothstep(hw2, hw2 + w2, d2));
		}
		// alphas are blended in linear light, so a small number already reads clearly on the dark board (0.03 shows
		// about as bright as 0.2 would in screen colour)
		float h = l * (band > 2.5 ? 0.034 : (band > 1.5 ? 0.028 : 0.022));
		h *= 1.0 - hatch_hidden;
		float A = h + a * (1.0 - h);
		c = (LS_THREAT * h + c * a * (1.0 - h)) / max(A, 0.0001);
		a = A;
	}
	ALBEDO = c;
	ALPHA = clamp(a, 0.0, 1.0) * cut_overlay_alpha;
}
