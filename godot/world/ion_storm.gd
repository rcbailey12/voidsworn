extends RefCounted
# Issue 368, R289; upgraded issue 2035 (AAA item 9) and issue 3129 (Direction S2):
# Turbulent dark Prussian-indigo plasma storm cells veined by braided magnetic current sheets,
# live Hollow Sun rim lighting, batched curved 3D internal plasma filaments, sheared charged ion motes,
# and decoupled surface-anchored St. Elmo's fire hull corona arcs on storm_drained ticks.
const LS := preload("res://render/line_style.gd")
const TICK_FLARE_SLOTS := 8
const TICK_SHADER := """
uniform vec4 tick_flares[%d];
uniform int tick_flare_count = 0;
float tick_light(vec2 world_xz) {
	float light = 0.0;
	for (int i = 0; i < tick_flare_count; i++) {
		vec2 tick_delta = world_xz - tick_flares[i].xz;
		// Overlapping cues must stay within the peak of a single cue.
		light = max(light, 1.8 * tick_flares[i].w * exp(-dot(tick_delta, tick_delta) / 144.0));
	}
	return light;
}
""" % TICK_FLARE_SLOTS

const CARDS := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
%NOISE%
%CARD_SUPPORT%
%COMBAT_LIGHTS%
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D mask_tex : filter_linear, repeat_disable;
uniform sampler2D billow_a : filter_linear_mipmap, repeat_enable;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 mask_box;
uniform vec3 sun_v = vec3(0.45, 0.70, 0.55);
uniform vec3 sun_col = vec3(1.0, 0.78, 0.56);
uniform float gas_time = 0.0;
uniform float height_scale = 1.0;
uniform float gain_a = 1.0;
uniform float hull_wisp_cap = 0.0;   // issue 3062: a thin wisp over a hull when on (world_living.gd HULL_WISP); 0 keeps the hard cut
uniform vec4 flashes[8];
""" + TICK_SHADER + """
varying vec4 cloud;
varying vec2 disc;
varying vec3 world;
void vertex() {
	cloud = INSTANCE_CUSTOM;
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	vec2 q = gas_card_offset(VERTEX.xy, cloud, c, INV_VIEW_MATRIX, height_scale);
	disc = VERTEX.xy * 2.0;
	c.xy += q * cloud.x;
	world = (INV_VIEW_MATRIX * c).xyz;
	POSITION = PROJECTION_MATRIX * c;
}
vec2 storm_foot(vec2 xz) {
	vec2 uv = (xz - mask_box.xy) * mask_box.zw;
	vec2 s = texture(mask_tex, uv).rg;
	float inside = step(0.0, uv.x) * step(0.0, uv.y) * step(uv.x, 1.0) * step(uv.y, 1.0);
	return s * inside;
}
void fragment() {
	float radius = length(disc);
	if (radius > 1.0) { discard; }
	vec2 mask0 = storm_foot(world.xz);
	if (mask0.g <= 0.001 && mask0.r <= 0.003) { discard; }
	float cam_d = length(CAMERA_POSITION_WORLD - world);
	// Board, Nov 29 (GAS5 STORM_C26): fade only cards right at the lens, so the storm keeps its blue at camera 26.
	float near_cam = smoothstep(3.0, 10.0, cam_d);
	if (near_cam <= 0.001) { discard; }
	float band = floor(cloud.w);
	float layer = gas_layer(band, world.y / height_scale);
	float rs = 1.0 - smoothstep(0.06, 1.0, radius);
	float shape = rs * rs * (3.0 - 2.0 * rs) * layer;
#ifdef HIGH_GAS_CARDS
	if (shape * near_cam * cloud.z < GAS_DENSITY_BOUND) { discard; }
#else
	if (shape * near_cam * cloud.z <= 0.0) { discard; }
#endif
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 opaque = (INV_VIEW_MATRIX * vec4(view_pos.xyz / view_pos.w, 1.0)).xyz;
	// RULEBOOK 10.4: opaque hulls stay crisp inside storm gas; issue 3062's test (off by default): a thin wisp in front.
	float over_hull = (depth > 0.000001 && opaque.y > -20.0) ? 1.0 : 0.0;
	if (over_hull > 0.5 && hull_wisp_cap <= 0.0) { discard; }
	float rate = band < 0.5 ? 0.6 : (band < 1.5 ? 1.0 : (band < 2.5 ? 1.6 : -0.4));
	vec3 p = world * vec3(0.055, 0.075, 0.055) + vec3(0.027, 0.009, 0.015) * gas_time * rate;
	vec3 layer_scale;
	vec3 layer_offset;
	vec2 edge_shift;
	gas_layer_style(band, layer_scale, layer_offset, edge_shift);
	vec3 pl = p * layer_scale + layer_offset;
	float warp = wvn3(gas_rot0(pl * 0.54 + vec3(4.0, 1.3, -2.1)));
	float warp2 = wvn3(gas_rot0(pl * 0.46 - vec3(5.2, -2.7, 3.4)));
	// Organic domain-warped footprint so storm boundaries never echo hex lines.
	vec2 wv = vec2(warp - 0.5, warp2 - 0.5) * 9.0 + edge_shift;
	vec2 fmask = storm_foot(world.xz + wv);
	if (fmask.g <= 0.001) { discard; }
	float close_k = 1.0 - smoothstep(45.0, 150.0, cam_d);
	vec3 warp_v = vec3(warp - 0.5, (warp + warp2 - 1.0) * 0.5, warp2 - 0.5) * 1.10;
	vec2 cn = gas_cloud3(pl + warp_v, close_k);
	float n = cn.x;
	float n_macro = cn.y;
	// Authored sculptural billow map fused with world-space 3D storm noise (RULEBOOK 6.9a).
	vec2 billow_uv = pl.xz * 0.23 + warp_v.xz * 0.14 + vec2(cloud.y * 0.37, -cloud.y * 0.29) + disc * 0.16;
	vec4 bsample = texture(billow_a, billow_uv);
	float n_sculpt = clamp(mix(n, n * 0.48 + bsample.a * 0.58, 0.62), 0.0, 1.0);
	float bar = mix(0.12, 0.26, smoothstep(0.5, 2.5, band)) + (0.52 - n_macro) * 0.34;
	float foot = fmask.g * smoothstep(bar, bar + 0.38, fmask.r);
	float lo_cut = band < 0.5 ? 0.29 : (band < 1.5 ? 0.33 : (band < 2.5 ? 0.38 : 0.42));
	float field = smoothstep(lo_cut, lo_cut + 0.36, n_sculpt);
	float density = shape * foot * field * near_cam * cloud.z;
	density *= clamp((-view_pos.z / view_pos.w + VERTEX.z) / 5.0, 0.0, 1.0);
	if (density < MIN_GAS_DENSITY) { discard; }
	// Live Hollow Sun directional self-shadow + baked volumetric billow normal response (issue 3129 S2).
	vec3 sdir = normalize(sun_v);
	float tau_s = smoothstep(0.30, 0.78, wvn3(gas_rot0(pl + warp_v + sdir * 0.26))) * 0.58
		+ smoothstep(0.30, 0.78, wvn3(gas_rot0(pl + warp_v + sdir * 0.56))) * 0.42;
	float sun_trans = exp(-tau_s * 1.95);
	vec3 b_norm = normalize(vec3(bsample.r * 2.0 - 1.0, bsample.g * 2.0 - 1.0, 0.78));
	vec3 s_view = normalize((VIEW_MATRIX * vec4(sdir, 0.0)).xyz);
	float n_dot_s = clamp(dot(b_norm, s_view) * 0.5 + 0.5, 0.0, 1.0);
	float rim = clamp(sun_trans * (0.45 + 0.55 * n_dot_s), 0.0, 1.0);
	// World-space ridged magnetic current veins + authored braided plasma flow inside dense pockets.
	float alt_k = clamp((world.y / height_scale + 6.0) / 22.0, 0.0, 1.0);
	vec2 flow_uv = vec2(dot(world.xz, vec2(0.017, 0.010)) - gas_time * 0.042, dot(world.xz, vec2(-0.010, 0.017)) + world.y * 0.018);
	vec4 fl1 = texture(flow_tex, flow_uv + warp_v.xz * 0.16);
	vec4 fl2 = texture(flow_tex, flow_uv * vec2(1.42, 1.28) + vec2(-gas_time * 0.028, 0.41) - warp_v.zx * 0.12);
	float ridge_n = wvn3(gas_rot0(pl * 1.38 + warp_v * 1.15 + vec3(3.7, 1.2, 7.4)));
	float ridge = pow(clamp(1.0 - abs(ridge_n * 2.0 - 1.0), 0.0, 1.0), 5.5);
	float pocket = smoothstep(0.34, 0.72, n_sculpt) * smoothstep(0.30, 0.66, n_macro);
	float alfven_w = 0.5 + 0.5 * sin(gas_time * 1.35 - dot(world.xz, vec2(0.072, 0.045)) + cloud.y * 6.2831);
	float alfven = 0.40 + 0.60 * alfven_w * alfven_w;
	float current_sheet = (ridge * 0.50 + fl1.b * 0.50) * pocket * alfven;
	float current_vein = clamp((fl1.r * 0.72 + fl2.g * 0.58) * (0.38 + 0.62 * ridge) * pocket * alfven, 0.0, 1.0);
	// Deep dark Prussian-indigo storm deck so crisp ships pop strongly against the storm cloud.
	float stratum_lit = band < 0.5 ? 0.60 : (band < 1.5 ? 0.94 : (band < 2.5 ? 1.05 : 0.90));
	float core_dark = bsample.b * mix(0.85, 0.25, alt_k);
	vec3 trough_col = vec3(0.006, 0.011, 0.024);
	vec3 deck_col = vec3(0.017, 0.036, 0.072);
	vec3 col = mix(trough_col, deck_col, field * mix(0.62, 1.02, alt_k) * (1.0 - core_dark * 0.45));
	// Cool-vs-warm Hollow Sun rim kiss on upper storm crests.
	vec3 sun_rim_col = mix(vec3(0.05, 0.15, 0.28), sun_col * 0.22, 0.42);
	col += sun_rim_col * rim * field * stratum_lit * mix(0.32, 1.08, alt_k);
	// Luminous braided magnetic current veins (saturated cyan-teal -> ice-cyan core, zero flat white).
	col += vec3(0.05, 0.46, 0.76) * current_sheet * 0.48 * mix(0.65, 1.05, alt_k);
	col += vec3(0.42, 0.88, 1.0) * current_vein * 0.72 * mix(0.70, 1.10, alt_k);
	float flash = tick_light(world.xz);
	for (int i = 0; i < 8; i++) {
		vec3 delta = world - flashes[i].xyz;
		flash += exp(-dot(delta, delta) / 240.0) * flashes[i].w;
	}
	col += vec3(0.10, 0.56, 1.02) * flash * (0.42 + 0.58 * field + current_vein * 0.65) * 1.25;
	col += combat_scatter_storm(world, field) * (0.42 * field);
	float weight = band < 0.5 ? 0.72 : (band < 1.5 ? 0.96 : (band < 2.5 ? 0.48 : 0.16));
	ALBEDO = col;
	float storm_a = (1.0 - exp(-density * weight * 2.55)) * gain_a;
	float max_a = band < 0.5 ? 0.68 : 0.58;
	// issue 3062: over a hull, keep only the densest strands, capped low (world_living.gd GAS_SHADER hull_wisp_cap)
	storm_a = mix(storm_a, min(storm_a * smoothstep(0.52, 0.82, n_sculpt), hull_wisp_cap), over_hull);
	ALPHA = min(max_a, storm_a);
}
"""

const FOG := """
shader_type fog;
%COMBAT_LIGHTS%
uniform sampler3D noise_tex : filter_linear, repeat_enable;
uniform sampler2D mask_tex : filter_linear, repeat_disable;
uniform vec4 mask_box;
uniform vec3 sun_v = vec3(0.45, 0.70, 0.55);
uniform vec3 sun_col = vec3(1.0, 0.78, 0.56);
uniform float gas_time = 0.0;
uniform float gain_a = 1.0;
uniform vec4 flashes[8];
""" + TICK_SHADER + """
void fog() {
	DENSITY = 0.0;
	ALBEDO = vec3(0.0);
	EMISSION = vec3(0.0);
	float height = smoothstep(-7.0, -1.5, WORLD_POSITION.y) * (1.0 - smoothstep(22.0, 31.5, WORLD_POSITION.y));
	// Issue 2035 (run 4): skip 3D noise fetches for froxels outside the rounded storm footprint.
	vec2 uv0 = (WORLD_POSITION.xz - mask_box.xy) * mask_box.zw;
	vec2 foot0 = texture(mask_tex, uv0).rg * step(0.0, uv0.x) * step(0.0, uv0.y) * step(uv0.x, 1.0) * step(uv0.y, 1.0);
	if (height > 0.001 && (foot0.g > 0.001 || foot0.r > 0.002)) {
		vec3 p = WORLD_POSITION * vec3(0.016, 0.022, 0.016) + vec3(0.0021, 0.00075, 0.0012) * gas_time;
		// Altitude wind shear separates lower dark storm deck from upper drifting wisps.
		float alt = clamp((WORLD_POSITION.y + 7.0) / 38.5, 0.0, 1.0);
		vec3 p_alt = p + vec3(0.06, -0.02, 0.04) * alt + vec3(0.0016, 0.0, 0.0009) * gas_time * (alt - 0.35);
		float warp = texture(noise_tex, p_alt * 0.55 + 0.31).r;
		float n = texture(noise_tex, p_alt + vec3(warp - 0.5) * 0.18).r;
		float n_sun = texture(noise_tex, p_alt + normalize(sun_v) * 0.042).r;
		vec2 wv = vec2(warp - 0.5, n - 0.5) * 9.0 + vec2(alt - 0.5, 0.5 - alt) * 3.0;
		vec2 uv = (WORLD_POSITION.xz + wv - mask_box.xy) * mask_box.zw;
		vec2 foot = texture(mask_tex, uv).rg;
		foot *= step(vec2(0.0), uv).x * step(vec2(0.0), uv).y * step(uv, vec2(1.0)).x * step(uv, vec2(1.0)).y;
		// Soft multi-deck vertical density profile instead of a uniform extruded box.
		float strata = 0.78 + 0.22 * cos((alt - 0.28) * 6.28318);
		float field = smoothstep(0.44, 0.72, n);
		float shape = foot.g * smoothstep(0.08, 0.62, foot.r) * height * strata;
		float ridge = pow(clamp(1.0 - abs(n * 2.0 - 1.0), 0.0, 1.0), 4.0) * field;
		float sun_rim = clamp(0.45 + (n - n_sun) * 2.2, 0.0, 1.0);
		float flash = tick_light(WORLD_POSITION.xz);
		for (int i = 0; i < 8; i++) {
			vec3 delta = WORLD_POSITION - flashes[i].xyz;
			flash += exp(-dot(delta, delta) / 240.0) * flashes[i].w;
		}
		DENSITY = field * shape * 0.040 * gain_a;
		vec3 rim_tint = mix(vec3(0.04, 0.11, 0.20), sun_col * 0.16, 0.38);
		ALBEDO = mix(vec3(0.015, 0.036, 0.072), vec3(0.08, 0.32, 0.46), ridge) + rim_tint * sun_rim * 0.4;
		EMISSION = mix(vec3(0.005, 0.010, 0.022), vec3(0.012, 0.035, 0.068), field) * mix(0.68, 1.0, alt);
		EMISSION += vec3(0.04, 0.22, 0.34) * ridge * mix(0.65, 1.05, alt);
		EMISSION += vec3(0.10, 0.52, 1.0) * flash * field * 2.4;
		EMISSION += combat_scatter_storm(WORLD_POSITION, field) * field * 0.48;
	}
}
"""

# Issue 3129 (Direction S2): batched curved 3D braided magnetic plasma ribbons embedded inside storm hexes
# (y = -1..+11), replacing floating vertical cartoon lightning clipart cards.
const FILAMENT := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float gas_time = 0.0;
uniform float gain_a = 1.0;
uniform float calm = 0.0;
uniform float hull_wisp_cap = 0.0;
""" + LS.GLSL + """
varying vec2 vArc;
varying vec4 vInst;
varying vec3 vWorld;
vec3 filament_pos(float s, vec3 origin, vec3 chord, vec3 arch_v, vec3 curl_v, float seed, float flow_t) {
	float arch = sin(s * 3.14159265);
	float sway = sin(s * 6.2831853 + seed * 6.2831853 + flow_t * 0.55) * 0.52
		+ sin(s * 12.5663706 - flow_t * 0.85 + seed * 11.3) * 0.14;
	return origin + chord * (s * 2.0 - 1.0) + arch_v * arch + curl_v * (sway * arch);
}
void vertex() {
	vInst = INSTANCE_CUSTOM; // r: surge intensity, g: surge travel 0..1, b: seed, a: half-width
	float s = UV.x;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 chord = MODEL_MATRIX[0].xyz;
	vec3 arch_v = MODEL_MATRIX[1].xyz;
	vec3 curl_v = MODEL_MATRIX[2].xyz;
	vec3 p = filament_pos(s, origin, chord, arch_v, curl_v, vInst.b, flow_t);
	vec3 p_next = filament_pos(min(s + 0.02, 1.0), origin, chord, arch_v, curl_v, vInst.b, flow_t);
	vec3 p_prev = filament_pos(max(s - 0.02, 0.0), origin, chord, arch_v, curl_v, vInst.b, flow_t);
	vec3 tang = p_next - p_prev;
	tang = length(tang) > 0.0001 ? normalize(tang) : normalize(chord);
	vec3 to_cam = CAMERA_POSITION_WORLD - p;
	vec3 side = cross(tang, to_cam);
	side = length(side) > 0.0001 ? normalize(side) : vec3(0.0, 1.0, 0.0);
	float swell = mix(0.72, 1.18, clamp(vInst.r, 0.0, 1.0));
	vec3 world_p = p + side * (VERTEX.y * 2.0) * vInst.a * swell;
	vWorld = world_p;
	vArc = vec2(s, VERTEX.y * 2.0);
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(world_p, 1.0));
}
void fragment() {
	float surge = vInst.r;
	if (surge <= 0.004) { discard; }
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 opaque = (INV_VIEW_MATRIX * vec4(vp.xyz / vp.w, 1.0)).xyz;
	// RULEBOOK 10.4 (R82b): hulls stay crisp; internal cloud filaments stay behind ships.
	if (depth > 0.000001 && opaque.y > -20.0 && hull_wisp_cap <= 0.0) { discard; }
	float s = vArc.x;
	float y = vArc.y;
	float travel = vInst.g;
	float seed = vInst.b;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	float ends = smoothstep(0.0, 0.14, s) * (1.0 - smoothstep(0.86, 1.0, s));
	if (ends <= 0.001) { discard; }
	// Smooth travelling surge wave along the magnetic field line (ambient shimmer at rest, braided cascade on surge).
	float active_k = smoothstep(0.18, 0.55, surge);
	float surge_d = (s - travel) * 2.7;
	float wave = mix(0.75 + 0.25 * sin(s * 9.4247 - flow_t * 2.2 + seed * 6.2831),
		0.22 + 0.78 * exp(-(surge_d * surge_d)), active_k);
	float amp = surge * wave * ends;
	vec4 fl1 = texture(flow_tex, vec2(s * 2.2 - flow_t * 0.92 + seed, y * 0.42 + 0.5 + seed * 1.7));
	vec4 fl2 = texture(flow_tex, vec2(s * 3.4 - flow_t * 1.48 - seed * 1.3, y * 0.46 + 0.5 - seed * 2.1));
	// Occluding deep electric-blue sheath framing the braided razor filaments (ECLIPSE_ARC craft).
	float sheath_r = max(0.24, 0.56 + (fl1.b - 0.5) * 0.34 + (fl2.b - 0.5) * 0.18);
	float sheath = (1.0 - smoothstep(sheath_r * 0.20, sheath_r, abs(y))) * (0.48 + 0.52 * fl1.b);
	float haze = exp(-y * y * 4.2) * (0.20 + 0.30 * fl2.b);
	// Three independent braided razor-thin plasma strands (pixel-floor guarded so they never bloat or vanish).
	float px_y = max(fwidth(y), 0.003);
	float twist = s * 18.85 - flow_t * 4.2 + seed * 6.2831;
	float spread = 0.14 + 0.18 * fl1.b + 0.12 * active_k;
	float f0 = sin(twist) * spread + (fl1.r - 0.5) * 0.20;
	float f1 = sin(twist * 1.17 + 2.094) * spread * 0.85 + (fl2.g - 0.5) * 0.22;
	float f2 = sin(twist * 0.89 + 4.189) * spread * 1.05 - (fl1.g - 0.5) * 0.18;
	float w0 = max(0.048, px_y * 1.15);
	float w1 = max(0.036, px_y * 0.95);
	float w2 = max(0.040, px_y * 1.02);
	float d0 = (y - f0) / w0;
	float d1 = (y - f1) / w1;
	float d2 = (y - f2) / w2;
	float h0 = exp(-(d0 * d0)) * (0.55 + 0.45 * fl1.r);
	float h1 = exp(-(d1 * d1)) * (0.45 + 0.55 * fl2.g);
	float h2 = exp(-(d2 * d2)) * (0.40 + 0.60 * fl1.g);
	float braids = h0 + h1 * 0.82 + h2 * 0.66;
	float g0 = (y - f0) / (w0 * 3.0);
	float g1 = (y - f1) / (w1 * 2.8);
	float glow = exp(-(g0 * g0)) + exp(-(g1 * g1)) * 0.65;
	// Authored micro-forks peeling off the braided strands during surges.
	float forks = smoothstep(0.32, 0.88, fl1.r * 0.65 + fl2.g * 0.55) * exp(-y * y * 2.6) * (0.25 + 0.75 * active_k);
	float beads = fl1.a * braids * 0.45;
	// Saturated electric-blue sheath -> electric cyan skirt -> ice-cyan core (no blown-out flat white AgX clip).
	vec3 sheath_col = vec3(0.015, 0.08, 0.22) * (0.60 + 0.75 * fl1.b);
	vec3 col = sheath_col * sheath;
	col += LS_BOLT_SKIRT * (glow * 0.36 + sheath * 0.18 + forks * 0.26) * (0.45 + 0.75 * active_k);
	col += LS_BOLT_CORE * (braids * (0.48 + 0.52 * active_k) + forks * 0.28 + beads * 0.42);
	col += LS_BOLT_CORONA * (haze * 0.30 + glow * 0.16);
	float alpha = clamp((sheath * 0.68 + haze * 0.32 + braids * 0.86 + forks * 0.55) * amp * gain_a, 0.0, 0.90);
	if (alpha <= 0.002) { discard; }
	ALBEDO = col;
	ALPHA = alpha;
}
"""

# Issue 3129 (Direction S2): batched sheared drifting charged ion motes inside storm hexes.
const MOTES := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float gas_time = 0.0;
uniform float gain_a = 1.0;
uniform float calm = 0.0;
""" + LS.GLSL + """
varying vec2 vQ;
varying float vAlpha;
varying float vSeed;
void vertex() {
	// INSTANCE_CUSTOM: r size, g seed, b hex_x, a hex_z
	float size = INSTANCE_CUSTOM.r;
	float seed = INSTANCE_CUSTOM.g;
	vec2 hex_xz = INSTANCE_CUSTOM.ba;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	vec3 base_pos = MODEL_MATRIX[3].xyz;
	// Drift along magnetic shear lines and wrap smoothly inside the hex cell.
	vec3 shear = vec3(0.68, 0.10, 0.42);
	vec3 pos = base_pos;
	pos.xz = hex_xz + mod(pos.xz - hex_xz + shear.xz * flow_t * (0.75 + 0.55 * fract(seed * 7.3)) + 9.0, 18.0) - 9.0;
	pos.y = mod(pos.y + shear.y * flow_t + 2.5, 14.5) - 2.5;
	vec2 sv = (VIEW_MATRIX * vec4(shear, 0.0)).xy;
	float sl = length(sv);
	vec2 ax = sl > 0.0001 ? sv / sl : vec2(1.0, 0.0);
	vec2 ay = vec2(-ax.y, ax.x);
	float stretch = mix(2.4, 4.0, fract(seed * 13.7));
	vec4 c = VIEW_MATRIX * vec4(pos, 1.0);
	vQ = VERTEX.xy * 2.0;
	c.xy += (ax * VERTEX.x * stretch + ay * VERTEX.y * 0.52) * size;
	POSITION = PROJECTION_MATRIX * c;
	vec2 rel = abs(pos.xz - hex_xz);
	float edge = 8.4 - max(rel.x, rel.x * 0.5 + rel.y * 0.8660254);
	float pulse_w = 0.5 + 0.5 * sin(flow_t * (1.8 + fract(seed * 5.1) * 1.8) + seed * 31.4);
	float pulse = 0.45 + 0.55 * pulse_w * pulse_w;
	vAlpha = smoothstep(0.0, 2.2, edge) * pulse * mix(0.62, 0.32, calm);
	vSeed = seed;
}
void fragment() {
	if (abs(vQ.x) > 1.0 || abs(vQ.y) > 1.0 || vAlpha <= 0.005) { discard; }
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 opaque = (INV_VIEW_MATRIX * vec4(vp.xyz / vp.w, 1.0)).xyz;
	if (depth > 0.000001 && opaque.y > -20.0) { discard; }
	// Sample authored ion_filament_flow.png spark kernel & streak structure (RULEBOOK 6.9a).
	vec2 tile_uv = (vQ * 0.5 + 0.5) * 0.22 + vec2(fract(vSeed * 3.7), fract(vSeed * 9.1));
	vec4 fl = texture(flow_tex, tile_uv);
	float r = length(vec2(vQ.x * 0.92, vQ.y * 1.45));
	float kernel = exp(-r * r * 5.2) * (0.58 + 0.42 * fl.a + 0.25 * fl.r);
	float halo = exp(-r * r * 2.1) * (0.28 + 0.25 * fl.b);
	float body = max(kernel, halo * 0.55);
	vec3 col = mix(LS_BOLT_SKIRT, LS_BOLT_CORE, smoothstep(0.25, 0.85, kernel));
	float a = clamp(body * vAlpha * gain_a, 0.0, 0.85);
	if (a <= 0.004) { discard; }
	ALBEDO = col;
	ALPHA = a;
}
"""

# Issue 3129 (Direction S2): decoupled brief surface/hull-anchored St. Elmo's fire corona arcs on storm_drained ticks.
# Depth-tested against hulls so arcs stay anchored on the exterior hull ridge without obscuring hull plating (R82b).
const CORONA := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;
uniform float gas_time = 0.0;
uniform float calm = 0.0;
""" + LS.GLSL + """
varying vec2 vArc;
varying vec4 vInst;
vec3 corona_pos(float s, vec3 origin, vec3 chord, vec3 lift, vec3 side_v, float seed, float flow_t) {
	float arch = sin(s * 3.14159265);
	float crackle = sin(s * 12.5663706 + flow_t * 7.5 + seed * 19.0) * 0.28;
	return origin + chord * (s * 2.0 - 1.0) + lift * arch + side_v * (crackle * arch);
}
void vertex() {
	vInst = INSTANCE_CUSTOM; // r: age_norm 0..1, g: intensity, b: seed, a: half-width
	float s = UV.x;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 chord = MODEL_MATRIX[0].xyz;
	vec3 lift = MODEL_MATRIX[1].xyz;
	vec3 side_v = MODEL_MATRIX[2].xyz;
	vec3 p = corona_pos(s, origin, chord, lift, side_v, vInst.b, flow_t);
	vec3 p_n = corona_pos(min(s + 0.04, 1.0), origin, chord, lift, side_v, vInst.b, flow_t);
	vec3 p_p = corona_pos(max(s - 0.04, 0.0), origin, chord, lift, side_v, vInst.b, flow_t);
	vec3 tang = p_n - p_p;
	tang = length(tang) > 0.0001 ? normalize(tang) : normalize(chord);
	vec3 side = cross(tang, CAMERA_POSITION_WORLD - p);
	side = length(side) > 0.0001 ? normalize(side) : vec3(0.0, 1.0, 0.0);
	vec3 world_p = p + side * (VERTEX.y * 2.0) * vInst.a;
	vArc = vec2(s, VERTEX.y * 2.0);
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(world_p, 1.0));
}
void fragment() {
	float age_n = vInst.r;
	float intensity = vInst.g;
	if (intensity <= 0.005 || age_n >= 1.0) { discard; }
	float s = vArc.x;
	float y = vArc.y;
	float seed = vInst.b;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	float env = smoothstep(0.0, 0.14, age_n) * (1.0 - smoothstep(0.45, 1.0, age_n));
	float ends = smoothstep(0.0, 0.12, s) * (1.0 - smoothstep(0.88, 1.0, s));
	vec4 fl = texture(flow_tex, vec2(s * 2.8 - flow_t * 2.1 + seed, y * 0.44 + 0.5 + seed * 3.1));
	float px_y = max(fwidth(y), 0.005);
	float f0 = sin(s * 16.0 - flow_t * 8.0 + seed * 6.2831) * 0.22 + (fl.r - 0.5) * 0.24;
	float f1 = sin(s * 22.0 + flow_t * 6.5 - seed * 9.0) * 0.26 + (fl.g - 0.5) * 0.26;
	float w0 = max(0.075, px_y * 1.1);
	float w1 = max(0.055, px_y * 0.95);
	float c0 = (y - f0) / w0;
	float c1 = (y - f1) / w1;
	float arc = exp(-(c0 * c0)) * (0.55 + 0.45 * fl.r)
		+ exp(-(c1 * c1)) * (0.45 + 0.55 * fl.g) * 0.80;
	float sheath = (1.0 - smoothstep(0.12, 0.75, abs(y))) * (0.35 + 0.65 * fl.b);
	vec3 col = vec3(0.015, 0.08, 0.22) * sheath + LS_BOLT_SKIRT * (sheath * 0.38 + arc * 0.30) + LS_BOLT_CORE * arc * mix(0.35, 0.85, intensity);
	float a = clamp((sheath * 0.42 + arc * 0.88) * env * ends * intensity * mix(1.0, 0.78, calm), 0.0, 0.88);
	if (a <= 0.004) { discard; }
	ALBEDO = col;
	ALPHA = a;
}
"""
