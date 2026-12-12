extends RefCounted
# Issue 368, R289; upgraded issue 2035 (AAA item 9) and issue 3129 (Direction S2):
# Absorbing navy dust cells with a baked ionized rim,
# live Hollow Sun rim lighting, batched curved 3D internal plasma filaments, drifting charged ion motes,
# and decoupled surface-anchored St. Elmo's fire hull corona arcs on storm_drained ticks.
const LS := preload("res://render/line_style.gd")
const TICK_FLARE_SLOTS := 8
const TICK_SHADER := """
uniform vec4 flashes[8];
uniform int flash_count = 0;
uniform vec4 tick_flares[%d];
uniform int tick_flare_count = 0;
float tick_light(vec2 world_xz) {
	float light = 0.0;
	for (int i = 0; i < tick_flare_count; i++) {
		vec2 delta = world_xz - tick_flares[i].xz;
		// Overlapping cues must stay within the peak of a single cue.
		light = max(light, tick_flares[i].w * exp(-dot(delta, delta) / 64.0));
	}
	return light;
}
// Keep the documented 8-unit falloff for each strike. Overlaps take the
// brightest local source, so several bright branches cannot blow out a cell.
float discharge(vec3 wp) {
	float light = tick_light(wp.xz);
	for (int i = 0; i < flash_count; i++) {
		vec3 delta = wp - flashes[i].xyz;
		light = max(light, exp(-dot(delta, delta) / 64.0) * flashes[i].w);
	}
	return min(light, 1.0);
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
uniform sampler2D flow_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 mask_box;
uniform vec3 sun_v = vec3(0.45, 0.70, 0.55);
uniform vec3 sun_col = vec3(1.0, 0.78, 0.56);
uniform float gas_time = 0.0;
uniform float height_scale = 1.0;
uniform float gain_a = 1.0;
uniform float hull_wisp_cap = 0.0;   // issue 3062: a thin wisp over a hull when on (world_living.gd HULL_WISP); 0 keeps the hard cut
""" + TICK_SHADER + """
varying vec4 cloud;
varying vec2 disc;
varying vec3 card_world;
varying vec3 cell_sun;
void vertex() {
	cloud = INSTANCE_CUSTOM;
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	vec2 q = gas_card_offset(VERTEX.xy, cloud, c, INV_VIEW_MATRIX, height_scale);
	disc = VERTEX.xy * 2.0;
	c.xy += q * cloud.x;
	card_world = (INV_VIEW_MATRIX * c).xyz;
	cell_sun = gas_card_sun(cloud.y, normalize((VIEW_MATRIX * vec4(sun_v, 0.0)).xyz));
	POSITION = PROJECTION_MATRIX * c;
}
vec2 storm_foot(vec2 xz) {
	vec2 uv = (xz - mask_box.xy) * mask_box.zw;
	vec2 s = texture(mask_tex, uv).rg;
	float inside = step(0.0, uv.x) * step(0.0, uv.y) * step(uv.x, 1.0) * step(uv.y, 1.0);
	return s * inside;
}
// Card-local world units on a 26-unit reference puff. Scale the drift with
// the card so every size keeps the same 0.52 UV span and billow timing.
vec2 billow_uv(vec3 world, float rate) {
	vec3 p = world * 0.02 + vec3(0.004, 0.002, 0.0) * gas_time * rate;
	return p.xy;
}
void fragment() {
	vec3 world = card_world;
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
	if (layer * near_cam * cloud.z < GAS_DENSITY_BOUND) { discard; }
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 opaque = (INV_VIEW_MATRIX * vec4(view_pos.xyz / view_pos.w, 1.0)).xyz;
	// RULEBOOK 10.4: opaque hulls stay crisp inside storm gas; issue 3062's test (off by default): a thin wisp in front.
	float over_hull = (depth > 0.000001 && opaque.y > -20.0) ? 1.0 : 0.0;
	if (over_hull > 0.5 && hull_wisp_cap <= 0.0) { discard; }
	// One isolated Cycles cell in the card's own rotated plane. Never project the
	// repeating lightning braids onto the board or stretch them across depth.
	float rate = band < 0.5 ? 0.6 : (band < 1.5 ? 1.0 : (band < 2.5 ? 1.6 : -0.4));
	// Vary the silhouette inside the fully transparent border. Adjacent
	// cards cut different swirls out of the same absorbing dust cell.
	vec2 cell_uv = disc * 0.5 + 0.5;
	cell_uv += disc.yx * (1.0 - radius) * (fract(cloud.w) - 0.45) * vec2(0.26, -0.19);
	vec4 dust = texture(flow_tex, cell_uv);
	if (dust.a < MIN_GAS_DENSITY) { discard; }
	// The billow bake packs warped FBM relief in RG, cavity depth in B and
	// eroded density in A. Keep the broad drift and the footprint in lockstep.
	vec2 drift_uv = billow_uv(vec3(cell_uv * 26.0, 0.0), rate) + cloud.y;
	vec4 billow = texture(billow_a, drift_uv);
	vec2 wv = (billow.rg - 0.5) * 9.0;
	vec2 fmask = storm_foot(world.xz + wv);
	float foot = fmask.g * smoothstep(0.08, 0.56, fmask.r);
	float density = dust.a * layer * foot * near_cam * cloud.z;
	density *= clamp((-view_pos.z / view_pos.w + VERTEX.z) / 5.0, 0.0, 1.0);
	if (density < MIN_GAS_DENSITY) { discard; }
	// Fold a finer octave around the slow cavities. Rotate its normals back
	// with the inverse quarter turn. Erode the fringe and keep the core dense.
	vec2 fold_uv = vec2(-drift_uv.y, drift_uv.x) * 2.37 + vec2(0.31, 0.73);
	vec4 fold = texture(billow_a, fold_uv + (billow.ba - 0.5) * vec2(0.085, 0.022));
	float structure = billow.a * 0.62 + fold.a * 0.38;
	float core = smoothstep(0.54, 0.94, dust.a) * (1.0 - smoothstep(0.018, 0.105, dust.b));
	float cavity = max(billow.b, fold.b * 0.65);
	float extinction = core * (0.38 + 0.62 * cavity);
	float fringe = smoothstep(0.025, 0.46, structure + dust.b * 1.8);
	density *= mix(0.16 + fringe, 1.0 + 0.42 * extinction, core);
	vec2 slope = billow.rg - 0.5;
	slope += vec2(fold.g - 0.5, 0.5 - fold.r) * 0.48;
	vec3 normal_v = normalize(vec3(slope, 0.36));
	float facing = max(dot(normal_v, cell_sun), 0.0);
	float rim = facing * (1.0 - billow.b);
	float wisp = smoothstep(0.005, 0.15, dust.b);
	vec3 col = dust.rgb * (0.82 + 0.34 * rim * clamp(sun_col, vec3(0.0), vec3(1.0)));
	col *= (0.54 + 0.46 * fringe) * (1.0 - 0.66 * extinction);
	// Exposed folds carry cold scattered light. Slopes facing the landmark
	// catch a silver lining even with the sun behind the card.
	float grazing = max(dot(slope, cell_sun.xy), 0.0);
	float crest = smoothstep(0.014, 0.16, dust.b) * (1.0 - fold.b);
	float backlight = max(-cell_sun.z, 0.0) * (1.0 - cavity) * fringe;
	float lining = smoothstep(0.06, 0.55, grazing + 0.26 * rim + 0.22 * backlight);
	vec3 silver = vec3(0.15, 0.25, 0.43) * mix(vec3(1.0), clamp(sun_col, vec3(0.0), vec3(1.0)), 0.42);
	vec3 scatter = mix(vec3(0.032, 0.145, 0.36), silver, lining);
	col = mix(col, scatter, crest * (0.54 + 0.36 * lining));
	col += vec3(0.025, 0.064, 0.16) * core * fringe * lining * (1.0 - cavity);
	// Borrow a torn section of the baked rim inside each cell, offset per
	// stratum. A second, unwrapped cut through the dust avoids parallel bands.
	vec2 inner_uv = cell_uv + vec2(0.26, fract(cloud.w) * 0.26 - 0.13);
	inner_uv += (vec2(billow.b, fold.b) - 0.5) * 0.075;
	// Subtract the surrounding light at a coarser mip. Only narrow ridges
	// survive, with no hard contour or independent pulse as the camera moves.
	float strand_light = texture(flow_tex, inner_uv).b;
	float surround = texture(flow_tex, inner_uv, 2.5).b;
	float vein = core * smoothstep(0.014, 0.096, strand_light - 0.86 * surround) * (1.0 - billow.b);
	col = mix(col, vec3(0.024, 0.09, 0.20), vein * 0.78);
	// Light the embedded folds as well as the rim. Refused and reduced
	// surges peak at 0.22 and keep the original soft response.
	float flash = discharge(world);
	float sheet = flash * smoothstep(0.22, 0.62, flash);
	col += vec3(0.065, 0.24, 0.46) * flash * (0.055 + 0.945 * max(wisp, vein));
	col += vec3(0.13, 0.60, 1.20) * sheet * (0.20 + 0.55 * fringe * (1.0 - cavity) + 0.25 * max(vein, wisp));
	col += combat_scatter_storm(world, dust.a) * (0.08 + 0.20 * wisp);
	ALBEDO = col;
	float weight = band < 1.5 ? 1.0 : (band < 2.5 ? 0.60 : 0.24);
	float storm_a = (1.0 - exp(-density * weight * 1.65)) * gain_a;
	float max_a = band < 1.5 ? 0.58 : 0.32;
	// issue 3062: over a hull, keep only the densest strands, capped low (world_living.gd GAS_SHADER hull_wisp_cap)
	storm_a = mix(storm_a, min(storm_a * smoothstep(0.52, 0.82, dust.a), hull_wisp_cap), over_hull);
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
		// Compare the same fold toward the sun. Offset each axis differently
		// so the volume does not shear along a single diagonal.
		vec3 fold_p = p_alt + vec3(0.18, -0.09, 0.12) * (warp - 0.5);
		float n = texture(noise_tex, fold_p).r;
		float n_sun = texture(noise_tex, fold_p + normalize(sun_v) * 0.042).r;
		vec2 wv = vec2(warp - 0.5, n - 0.5) * 9.0 + vec2(alt - 0.5, 0.5 - alt) * 3.0;
		vec2 uv = (WORLD_POSITION.xz + wv - mask_box.xy) * mask_box.zw;
		vec2 foot = texture(mask_tex, uv).rg;
		foot *= step(vec2(0.0), uv).x * step(vec2(0.0), uv).y * step(uv, vec2(1.0)).x * step(uv, vec2(1.0)).y;
		// Soft multi-deck vertical density profile instead of a uniform extruded box.
		float strata = 0.78 + 0.22 * cos((alt - 0.28) * 6.28318);
		float field = smoothstep(0.44, 0.72, n);
		float shape = foot.g * smoothstep(0.08, 0.62, foot.r) * height * strata;
		float pocket = smoothstep(0.54, 0.73, n) * smoothstep(0.42, 0.64, n_sun);
		float ridge = field * (1.0 - smoothstep(0.52, 0.68, n));
		float sun_rim = smoothstep(0.0, 0.16, n - n_sun);
		DENSITY = field * shape * (0.017 + 0.005 * pocket) * gain_a;
		vec3 rim_tint = mix(vec3(0.025, 0.05, 0.10), sun_col * 0.06, 0.38);
		ALBEDO = vec3(0.012, 0.022, 0.044) * (1.0 - 0.62 * pocket) + rim_tint * sun_rim * ridge;
		EMISSION = vec3(0.003, 0.008, 0.018) * ridge * field;
		float flash = discharge(WORLD_POSITION);
		vec3 sheet = vec3(0.075, 0.33, 0.72) * smoothstep(0.22, 0.62, flash) * (1.0 - 0.65 * pocket);
		EMISSION += (vec3(0.035, 0.14, 0.28) + sheet) * flash * field;
		EMISSION += combat_scatter_storm(WORLD_POSITION, field) * field * 0.24;
	}
}
"""

# Both arc meshes use a cubic spine with fixed endpoints. The bend and skew are
# the even and odd parts of the two interior control offsets.
const ARC_SHAPE := """
vec3 arc_point(float s, float y, vec3 origin, vec3 chord, vec3 bend, vec3 skew, float width, vec3 eye) {
	float t = 2.0 * s - 1.0;
	float arch = 4.0 * s * (1.0 - s);
	vec3 p = origin + chord * t + (bend + skew * t) * arch;
	// Analytic derivatives in t. The camera-facing binormal stays perpendicular
	// to the projected tangent. Keep the inner edge inside its radius of curvature.
	vec3 tangent = chord - 2.0 * t * bend + (1.0 - 3.0 * t * t) * skew;
	vec3 accel = -2.0 * bend - 6.0 * t * skew;
	vec3 sight = eye - p;
	vec3 side = cross(tangent, sight * inversesqrt(max(dot(sight, sight), 0.00001)));
	float speed_sq = dot(side, side);
	side *= inversesqrt(max(speed_sq, 0.00001));
	float limit = 0.62 * speed_sq / max(abs(dot(accel, side)), 0.0001);
	float tapered = width * smoothstep(0.0, 0.72, arch);
	// A smooth minimum avoids a visible corner where the width limit takes over.
	float span = tapered * limit * inversesqrt(max(tapered * tapered + limit * limit, 0.00001));
	return p + side * y * span;
}
float arc_fade(vec2 uv) {
	float tips = smoothstep(0.0, 0.22, min(uv.x, 1.0 - uv.x));
	float edges = 1.0 - smoothstep(0.45, 1.0, abs(uv.y));
	return tips * tips * edges * edges;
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
""" + LS.GLSL + ARC_SHAPE + """
varying vec2 vArc;
varying vec4 vInst;
void vertex() {
	vInst = INSTANCE_CUSTOM; // r: surge intensity, g: surge travel 0..1, b: seed, a: half-width
	float s = UV.x;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 chord = MODEL_MATRIX[0].xyz;
	vec3 arch_v = MODEL_MATRIX[1].xyz;
	vec3 curl_v = MODEL_MATRIX[2].xyz;
	float roll = vInst.b * 6.2831853 + flow_t * 0.55;
	vec3 bend = arch_v + curl_v * (0.38 * sin(roll));
	vec3 skew = curl_v * (1.08 + 0.36 * cos(roll * 1.37));
	float swell = mix(0.68, 1.03, clamp(vInst.r, 0.0, 1.0));
	vec3 world_p = arc_point(s, VERTEX.y * 2.0, origin, chord, bend, skew, vInst.a * swell, CAMERA_POSITION_WORLD);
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
	bool over_hull = depth > 0.000001 && opaque.y > -20.0;
	if (over_hull && hull_wisp_cap <= 0.0) { discard; }
	float s = vArc.x;
	float y = vArc.y;
	float travel = vInst.g;
	float seed = vInst.b;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	float ends = arc_fade(vArc);
	// Smooth travelling surge wave along the magnetic field line (ambient shimmer at rest, braided cascade on surge).
	float active_k = smoothstep(0.22, 0.55, surge);
	float surge_d = (s - travel) * 2.2;
	float phase = s * 9.4247 + seed * 6.2831;
	float wave = mix(0.75 - 0.25 * sin(gas_time * 2.2 * mix(1.0, 0.35, calm) - phase),
		0.40 + 0.60 * exp(-(surge_d * surge_d)), active_k);
	float amp = surge * wave;
	vec4 fl1 = texture(flow_tex, vec2(s * 2.2 - flow_t * 0.92 + seed, y * 0.42 + 0.5 + seed * 1.7));
	vec4 fl2 = texture(flow_tex, vec2(s * 3.4 - flow_t * 1.48 - seed * 1.3, y * 0.46 + 0.5 - seed * 2.1));
	// Occluding deep electric-blue sheath framing the braided razor filaments (ECLIPSE_ARC craft).
	float sheath_r = max(0.24, 0.56 + (fl1.b - 0.5) * 0.34 + (fl2.b - 0.5) * 0.18);
	float sheath = (1.0 - smoothstep(sheath_r * 0.20, sheath_r, abs(y))) * (0.48 + 0.52 * fl1.b);
	float haze = exp(-y * y * 4.2) * (0.20 + 0.30 * fl2.b);
	// Three independent braided razor-thin plasma strands (pixel-floor guarded so they never bloat or vanish).
	float px_y = clamp(fwidth(y), 0.003, 0.19);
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
	float fork_mask = max(fl1.r, fl2.g);
	float forks = smoothstep(0.22, 0.82, fork_mask) * exp(-y * y * 1.8) * (0.12 + 0.88 * active_k);
	float beads = fl1.a * braids * 0.45;
	// Saturated electric-blue sheath -> electric cyan skirt -> ice-cyan core (no blown-out flat white AgX clip).
	vec3 sheath_col = vec3(0.015, 0.08, 0.22) * (0.60 + 0.75 * fl1.b);
	vec3 col = sheath_col * sheath;
	col += LS_BOLT_SKIRT * (glow * 0.36 + sheath * 0.18 + forks * 0.26) * (0.45 + 0.75 * active_k);
	float charge = braids * (0.48 + 1.52 * active_k) + forks * 0.74 + beads * 0.56;
	// Roll off the bright intersections without flattening the cyan skirt.
	col += LS_BOLT_CORE * (charge / (1.0 + 0.34 * charge));
	col += LS_BOLT_CORONA * (haze * 0.30 + glow * 0.16);
	// Optical thickness falls off through the outer envelope. Fade after
	// saturation so even overlapping hot cores dissolve at the boundaries.
	float column = (1.0 - y * y) * (0.64 + 0.30 * fl1.b + 0.24 * fl2.b);
	float plasma = sheath * 0.48 + haze * 0.36 + glow * 0.18 + braids * (0.86 + 0.64 * active_k) + forks * 0.88;
	float alpha = min(0.90, plasma * amp * gain_a * column) * ends;
	if (alpha <= 0.002) { discard; }
	ALBEDO = col;
	ALPHA = over_hull ? min(alpha, hull_wisp_cap) : alpha;
}
"""

# Issue 3129 (Direction S2): batched drifting charged ion motes inside storm hexes.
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
	// Independent, bounded eddies. There is no shared velocity or restart seam.
	float phase = seed * 6.2831853;
	float drift = flow_t * mix(0.12, 0.31, fract(seed * 17.3));
	vec3 pos = base_pos + vec3(0.86 * sin(phase + drift),
		0.48 * cos(phase * 3.0 - drift * 0.79), 0.91 * sin(phase * 7.0 - drift * 1.13));
	float angle = phase * 5.0 + drift * 0.42;
	vec2 ax = vec2(cos(angle), sin(angle));
	vec2 ay = vec2(-ax.y, ax.x);
	float aspect = mix(0.76, 1.0, fract(seed * 13.7));
	vec4 c = VIEW_MATRIX * vec4(pos, 1.0);
	vQ = VERTEX.xy * 2.0;
	c.xy += (ax * VERTEX.x + ay * VERTEX.y * aspect) * size;
	POSITION = PROJECTION_MATRIX * c;
	vec2 rel = abs(pos.xz - hex_xz);
	float edge = 8.4 - max(rel.x, rel.x * 0.5 + rel.y * 0.8660254);
	float pulse_w = 0.5 + 0.5 * sin(flow_t * (1.8 + fract(seed * 5.1) * 1.8) + seed * 31.4);
	float pulse = 0.45 + 0.55 * pulse_w * pulse_w;
	float vertical_fade = smoothstep(-2.5, -1.5, pos.y) * (1.0 - smoothstep(11.0, 12.0, pos.y));
	vAlpha = smoothstep(0.0, 2.2, edge) * vertical_fade * pulse * mix(0.62, 0.32, calm);
	vSeed = seed;
}
void fragment() {
	float r2 = dot(vQ, vQ);
	if (r2 >= 1.0 || vAlpha <= 0.005) { discard; }
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 opaque = (INV_VIEW_MATRIX * vec4(vp.xyz / vp.w, 1.0)).xyz;
	if (depth > 0.000001 && opaque.y > -20.0) { discard; }
	// Sample authored ion_arc_braids.png spark and sheath structure (RULEBOOK 6.9a).
	vec2 tile_uv = (vQ * 0.5 + 0.5) * 0.22 + vec2(fract(vSeed * 3.7), fract(vSeed * 9.1));
	vec4 fl = texture(flow_tex, tile_uv);
	float kernel = exp(-r2 * 14.0) * (0.65 + 0.32 * fl.a + 0.18 * fl.r);
	float halo = exp(-r2 * 3.8) * (0.12 + 0.22 * fl.b);
	float body = (kernel + halo) * (1.0 - r2);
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
""" + LS.GLSL + ARC_SHAPE + """
varying vec2 vArc;
varying vec4 vInst;
void vertex() {
	vInst = INSTANCE_CUSTOM; // r: age_norm 0..1, g: intensity, b: seed, a: half-width
	float s = UV.x;
	float flow_t = gas_time * mix(1.0, 0.35, calm);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 chord = MODEL_MATRIX[0].xyz;
	vec3 lift = MODEL_MATRIX[1].xyz;
	vec3 side_v = MODEL_MATRIX[2].xyz;
	float flicker = sin(flow_t * 7.5 + vInst.b * 19.0);
	vec3 world_p = arc_point(s, VERTEX.y * 2.0, origin, chord, lift, side_v * (0.72 * flicker), vInst.a, CAMERA_POSITION_WORLD);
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
	float ends = arc_fade(vArc);
	vec4 fl = texture(flow_tex, vec2(s * 2.8 - flow_t * 2.1 + seed, y * 0.44 + 0.5 + seed * 3.1));
	float px_y = clamp(fwidth(y), 0.005, 0.24);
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
	float a = clamp((sheath * 0.42 + arc * 0.88) * env * intensity * mix(1.0, 0.78, calm), 0.0, 0.88) * ends;
	if (a <= 0.004) { discard; }
	ALBEDO = col;
	ALPHA = a;
}
"""
