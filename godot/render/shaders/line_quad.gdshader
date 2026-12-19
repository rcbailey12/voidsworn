shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col = vec4(1.0);
uniform float qw = 3.0;
uniform float wide = 1.0;
uniform float max_px = 0.0;   // issue 2464: a screen-width ceiling in pixels (0 = none), after the hover widening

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

void fragment() {
	float x = abs(UV.x - 0.5) * qw;
	float fw = max(fwidth(UV.x) * qw, 0.0001);   // issue 2464: before the abs, so the middle of the line has no kink (dark dots)
	float px = ls_px(UV.x) * qw;   // Codex sol round 3: the width takes the true screen gradient; fwidth only softens the edge
	float w0 = ls_core_w(px);
	float w = w0 * wide;
	if (max_px > 0.0) { w = min(w, max(max_px, LS_CORE_PX) * px); w0 = min(w0, w); }
	float aa = min(fw, LS_AA_K * px);
	float l = (1.0 - smoothstep(0.5 * w - 0.5 * aa, 0.5 * w + 0.5 * aa, x)) * ls_dim(max(w0, LS_CORE_W));
	ALBEDO = col.rgb * col.a * l;
}
