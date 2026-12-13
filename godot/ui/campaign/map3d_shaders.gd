extends RefCounted
# Shaders for the 3D sector map (G3, R51): the star system around the Hollow Sun. Presentation only.
# Every shader uses only TIME and its own uniforms (no global uniforms), so the map never depends on the battle world's
# globals. HDR colours above 1 feed the map's glow (bloom).

const HS_SHARED := preload("res://world/sky/hollow_sun_shader.gd")

static func map_sky() -> String:
	# Issue 2662: map_sun_dir, map_saturation, map_heat and map_star_void are native uniforms on world_sky.gd SKY.
	return preload("res://world/world_sky.gd").SKY

const INFALL := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float gain = 0.5;
uniform vec3 centre = vec3(0.0);
varying float heat;
void vertex() {
	vec3 p = MODEL_MATRIX[3].xyz - centre;
	float phase = fract(TIME * 0.06 + INSTANCE_CUSTOM.r);
	// Instance positions are in the ring's local space. Shrink their orbit toward its centre, then recycle.
	VERTEX += inverse(mat3(MODEL_MATRIX)) * (-p * phase * 0.6);
	heat = sin(phase * 3.14159265);
}
void fragment() { ALBEDO = vec3(0.7, 0.25, 0.06) * gain * heat; }
"""

const NOISE := """
float mh3(vec3 p) { p = fract(p * 0.3183099 + vec3(0.11, 0.17, 0.13)); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float mn3(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(mh3(i), mh3(i + vec3(1.0, 0.0, 0.0)), f.x), mix(mh3(i + vec3(0.0, 1.0, 0.0)), mh3(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(mh3(i + vec3(0.0, 0.0, 1.0)), mh3(i + vec3(1.0, 0.0, 1.0)), f.x), mix(mh3(i + vec3(0.0, 1.0, 1.0)), mh3(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}
float mfbm(vec3 p, int octs) { float amp = 0.5; float sum = 0.0; for (int k = 0; k < 6; k++) { if (k >= octs) break; sum += amp * mn3(p); p = p * 2.03 + 3.1; amp *= 0.5; } return sum; }
float mh2(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float mn2(vec2 p) { vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mh2(i), mh2(i + vec2(1.0, 0.0)), f.x), mix(mh2(i + vec2(0.0, 1.0)), mh2(i + vec2(1.0, 1.0)), f.x), f.y); }
float mfbm2(vec2 p, int octs) { float amp = 0.5; float sum = 0.0; for (int k = 0; k < 6; k++) { if (k >= octs) break; sum += amp * mn2(p); p = p * 2.03 + vec2(1.7, 9.2); amp *= 0.5; } return sum; }
vec3 hue(float h) { return clamp(abs(fract(h + vec3(0.0, 0.6667, 0.3333)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); }
"""

# The deep background: three star layers (tiny and many, medium, few bright ones with a soft cross), the galaxy's band,
# nebula clouds in the sector's colours, dark dust lanes cutting through them. q = 1 high quality, 0 low.
const SKY := """
shader_type sky;
render_mode use_debanding;
""" + NOISE + """
uniform vec3 c1 = vec3(0.2, 0.3, 0.6);
uniform vec3 c2 = vec3(0.6, 0.2, 0.4);
uniform vec3 c3 = vec3(1.0, 0.6, 0.35);
uniform float seed = 0.0;
uniform float q = 1.0;
vec3 star_layer(vec3 d, float scale, float keep, float size, float gain) {
	vec3 p = d * scale;
	vec3 cell = floor(p);
	float h = mh3(cell + seed);
	if (h > keep) return vec3(0.0);
	vec3 sp = cell + 0.3 + 0.4 * vec3(mh3(cell + 1.7), mh3(cell + 4.1), mh3(cell + 8.3));
	float dd = length(p - sp);
	float b = exp(-dd * dd / (size * size));
	float t = mh3(cell + 12.9);
	vec3 col = mix(vec3(0.62, 0.74, 1.0), vec3(1.0, 0.86, 0.66), t);
	col = mix(col, vec3(1.0, 0.62, 0.45), step(0.92, t));
	float tw = mh3(cell + 3.3);
	return col * b * gain * (0.35 + 1.4 * pow(1.0 - h / keep, 3.0)) * (0.7 + 0.6 * tw);
}
void sky() {
	vec3 d = EYEDIR;
	int oct = q > 0.5 ? 5 : 3;
	vec3 col = vec3(0.0035, 0.005, 0.011);
	// the galaxy's band, tilted across the sky
	vec3 gn = normalize(vec3(0.32, 1.0, 0.18));
	float gb = dot(d, gn);
	float band = exp(-gb * gb * 9.0);
	float bn = mfbm(d * 3.5 + seed, oct);
	col += vec3(0.05, 0.05, 0.07) * band * (0.4 + bn);
	// nebula: two layers in the sector's colours, warped
	vec3 w = d * 1.7 + vec3(seed * 0.37);
	float n1 = mfbm(w + mfbm(w * 1.9, oct) * 1.2, oct);
	float n2 = mfbm(d * 3.1 + vec3(5.2, seed, 1.3) + n1 * 1.4, oct);
	float neb = smoothstep(0.42, 0.85, n1) * (0.55 + 0.6 * band);
	col += c1 * neb * 0.32;
	col += c2 * smoothstep(0.5, 0.95, n2) * neb * 0.5;
	col += c3 * pow(smoothstep(0.62, 1.0, n2 * n1 * 1.9), 2.0) * 0.18;
	// dark dust lanes
	float dust = smoothstep(0.48, 0.72, mfbm(d * 5.3 + vec3(2.0, seed, 7.0), oct));
	col *= 1.0 - dust * 0.75 * (0.4 + band);
	// stars
	vec3 s = star_layer(d, 520.0, 0.42, 0.10, 0.55);
	s += star_layer(d, 230.0, 0.16, 0.11, 1.1);
	if (q > 0.5) s += star_layer(d, 1100.0, 0.5, 0.09, 0.28);
	vec3 bp = d * 70.0; vec3 bc = floor(bp);
	if (mh3(bc + seed + 0.5) < 0.05) {
		vec3 sp = bc + 0.35 + 0.3 * vec3(mh3(bc + 2.2), mh3(bc + 5.5), mh3(bc + 9.9));
		vec3 off = bp - sp; float dd = length(off);
		float core = exp(-dd * dd / 0.004);
		float cross = exp(-abs(off.x) * 60.0) * exp(-abs(off.y) * 6.0) + exp(-abs(off.y) * 60.0) * exp(-abs(off.x) * 6.0);
		vec3 bcol = mix(vec3(0.7, 0.8, 1.0), vec3(1.0, 0.85, 0.7), mh3(bc + 7.0));
		s += bcol * (core * 3.0 + cross * 0.35) * (1.0 - dust * 0.6);
	}
	col += s * (1.0 - dust * 0.5);
	COLOR = col;
}
"""

# Near stars as round points at a finite distance: when the camera moves they slide against the sky (parallax).
const STARPTS := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float px = 1.0;
varying vec4 vc;
void vertex() { vc = COLOR; POINT_SIZE = max(1.0, COLOR.a * 3.2 * px); }
void fragment() {
	vec2 q = POINT_COORD * 2.0 - 1.0;
	float r = dot(q, q);
	if (r > 1.0) discard;
	float a = exp(-r * 3.5);
	ALBEDO = vc.rgb * a * 1.6;
}
"""

# A big soft nebula sheet below the chart: a parallax layer between the chart and the sky.
const NEB_SHEET := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + """
uniform vec3 a = vec3(0.2, 0.3, 0.6);
uniform vec3 b = vec3(0.6, 0.2, 0.4);
uniform float gain = 0.25;
uniform float seed = 0.0;
uniform float oct = 5.0;
void fragment() {
	vec2 uv = UV - 0.5;
	float r = length(uv) * 2.0;
	float edge = 1.0 - smoothstep(0.35, 1.0, r);
	int o = int(oct);
	vec3 p = vec3(UV * 3.0, seed);
	float n = mfbm(p + mfbm(p * 2.0 + TIME * 0.004, o) * 1.3, o);
	float m = smoothstep(0.38, 0.9, n) * edge;
	float d = smoothstep(0.55, 0.75, mfbm(p * 2.4 + 9.0, o));
	vec3 c = mix(a, b, smoothstep(0.45, 0.8, n)) * m * (1.0 - d * 0.7);
	ALBEDO = c * gain;
}
"""

# A soft radial glow on a camera-facing quad (the Hollow Sun's haze, node halos, light flares).
const GLOW := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(1.0, 0.5, 0.2, 1.0);
uniform float power = 2.0;
uniform float gain = 1.0;
uniform float pulse = 0.0;
uniform float hole = 0.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}
void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float a = pow(clamp(1.0 - r, 0.0, 1.0), power) * (1.0 - hole * smoothstep(0.35, 0.0, r));
	float p = 1.0 + pulse * 0.35 * sin(TIME * 2.4);
	ALBEDO = col.rgb * a * col.a * gain * p;
}
"""

# Planets, lit by the fire round the Hollow Sun: rocky, ocean world, gas giant bands, ice, lava with glowing cracks.
# kind: 0 rock, 1 terran, 2 gas, 3 ice, 4 lava, 5 barren moon.
const PLANET := """
shader_type spatial;
render_mode shadows_disabled;
""" + NOISE + """
uniform vec3 a : source_color = vec3(0.55, 0.42, 0.3);
uniform vec3 b : source_color = vec3(0.22, 0.15, 0.1);
uniform vec3 atmo : source_color = vec3(0.5, 0.7, 1.0);
uniform float kind = 0.0;
uniform float seed = 0.0;
uniform float q = 1.0;
uniform vec3 sun_pos = vec3(0.0);
uniform float night = 1.0;
varying vec3 lp;
varying vec3 wn;
varying vec3 wp;
void vertex() { lp = VERTEX; wn = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz; wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 p = normalize(lp);
	int o = q > 0.5 ? 6 : 4;
	float dark = 1.0 - smoothstep(-0.3, 0.05, dot(normalize(wn), normalize(sun_pos - wp)));   // the night side
	float city = 0.0;
	float city_halo = 0.0;
	float land_k = 0.0;
	float cloud_k = 0.0;
	vec3 s = p * 2.3 + seed;
	vec3 col; float rough = 0.85; vec3 em = vec3(0.0);
	if (kind > 1.5 && kind < 2.5) {
		float t = p.y * 7.0 + mfbm(p * vec3(1.5, 6.0, 1.5) + seed, o) * 1.6;
		float bands = 0.5 + 0.5 * sin(t * 2.6) * (0.7 + 0.3 * sin(t * 7.3));
		col = mix(b, a, bands);
		col = mix(col, atmo * 0.6, smoothstep(0.75, 0.95, mfbm(p * 6.0 + seed, o)) * 0.4);
		rough = 0.7;
	} else {
		float h = mfbm(s + mfbm(s * 2.0, o) * 0.6, o);
		float det = mfbm(p * 11.0 + seed, o);
		if (kind > 0.5 && kind < 1.5) {
			float land = smoothstep(0.49, 0.53, h);
			float coast = 1.0 - smoothstep(0.0, 0.08, max(h - 0.50, 0.0));
			float lowland = 1.0 - smoothstep(0.57, 0.66, h);
			float lat_band = 1.0 - smoothstep(0.38, 0.68, p.y * p.y);
			float habitable = land * lat_band * clamp(coast * 0.82 + lowland * 0.48, 0.0, 1.0);
			vec3 uw = vec3(mfbm(p * 3.0 + seed + 3.1, 3), mfbm(p * 3.0 + seed + 9.7, 3), mfbm(p * 3.0 + seed + 17.3, 3)) - 0.5;
			float basin_raw = mfbm(p * 4.4 + uw * 0.7 + seed + 5.2, 4);
			float basin = smoothstep(0.44, 0.62, basin_raw);
			float artery_n = 1.0 - abs(mfbm(p * 8.2 + uw * 0.85 + seed + 13.7, 4) * 2.0 - 0.94);
			float artery = smoothstep(0.84, 0.985, artery_n) * smoothstep(0.38, 0.56, basin_raw);
			float sprawl = smoothstep(0.46, 0.64, mfbm(p * 11.5 + uw * 0.5 + seed + 23.1, 4));
			float cl = smoothstep(0.5, 0.75, mfbm(p * 3.2 + vec3(TIME * 0.004, 0.0, seed), o));
			land_k = land;
			cloud_k = cl;
			city_halo = habitable * clamp(basin * 0.75 + artery * 0.45, 0.0, 1.0);
			city = habitable * clamp(basin * sprawl * 0.92 + artery * 0.48, 0.0, 1.0);
			col = mix(b, mix(a, a * 0.6, det), land);
			rough = mix(0.3, 0.9, land);
			col = mix(col, vec3(0.92), cl * 0.75);
			col = mix(col, vec3(0.95), smoothstep(0.78, 0.9, abs(p.y)));
		} else if (kind > 2.5 && kind < 3.5) {
			col = mix(b, a, smoothstep(0.3, 0.7, h)) * (0.85 + 0.3 * det);
			rough = 0.45;
		} else if (kind > 3.5 && kind < 4.5) {
			col = mix(b, a, smoothstep(0.35, 0.7, h)) * (0.7 + 0.3 * det);
			float ridge = smoothstep(0.04, 0.0, abs(mfbm(p * 5.0 + seed, o) - 0.5));
			em = vec3(1.0, 0.35, 0.06) * ridge * 2.2;
		} else {
			col = mix(b, a, smoothstep(0.3, 0.7, h)) * (0.75 + 0.45 * det);
			float cr = smoothstep(0.62, 0.66, mfbm(p * 7.0 + seed + 2.0, o));
			col *= 1.0 - cr * 0.35;
		}
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
	float f = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float city_limb = smoothstep(0.12, 0.56, ndv);
	float halo_limb = smoothstep(0.06, 0.42, ndv);
	float clear_sky = 1.0 - smoothstep(0.16, 0.66, cloud_k);
	float halo_sky = 1.0 - smoothstep(0.40, 0.90, cloud_k) * 0.72;
	vec3 city_glow = vec3(1.0, 0.68, 0.34) * city * clear_sky * city_limb * 1.15 + vec3(0.84, 0.42, 0.14) * city_halo * halo_sky * halo_limb * 0.46;
	EMISSION = em * (0.35 + 0.65 * dark) + atmo * pow(f, 4.0) * 0.18 + city_glow * dark * night;
}
"""

# The atmosphere's rim: a slightly larger shell, brightest at the planet's edge on the side facing the fire.
const ATMO := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
uniform vec3 atmo : source_color = vec3(0.45, 0.7, 1.0);
uniform vec3 sun_pos = vec3(0.0);
uniform vec3 sun_col : source_color = vec3(1.0, 0.76, 0.54);
uniform float gain = 1.0;
uniform float sun_ground = 0.0;
varying vec3 wn;
varying vec3 wp;
void vertex() { wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz); wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 n = normalize(wn);
	vec3 v = normalize(CAMERA_POSITION_WORLD - wp);
	float f = 1.0 - clamp(dot(n, v), 0.0, 1.0);
	vec3 L_raw = sun_pos - wp;
	vec3 L = dot(L_raw, L_raw) > 1e-6 ? normalize(L_raw) : vec3(1.0, 0.0, 0.0);
	float ndl = dot(n, L);
	if (sun_ground > 0.5) {
		float lit = smoothstep(-0.18, 0.48, ndl);
		float rim = pow(max(f, 0.0), 5.5) * (1.0 - smoothstep(0.92, 1.0, f));
		vec3 rim_col = mix(atmo, sun_col, 0.35 * smoothstep(0.1, 0.7, ndl));
		ALBEDO = rim_col * rim * lit * 3.0 * gain;
	} else {
		float lit = clamp(ndl * 0.9 + 0.2, 0.0, 1.0);
		float rim = pow(f, 7.0) * (1.0 - smoothstep(0.93, 1.0, f));   // a thin bright limb, clear over the face
		ALBEDO = atmo * rim * lit * 4.0 * gain;
	}
}
"""

# Lit rocks and hull scraps for belts and wreck fields. INSTANCE_CUSTOM.r > 0.5 makes a scrap smoulder.
const ROCK := """
shader_type spatial;
render_mode shadows_disabled;
""" + NOISE + """
uniform vec3 tint : source_color = vec3(0.18, 0.17, 0.16);
uniform float metal = 0.1;
uniform float ember = 0.0;
uniform vec3 sun_pos = vec3(0.0);
uniform vec3 rim_col : source_color = vec3(1.0, 0.70, 0.34);
uniform float rim_strength = 0.0;
varying vec3 lp;
varying vec3 wp;
varying vec3 wn;
varying float smoulder;
void vertex() {
	lp = VERTEX;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn_raw = transpose(inverse(mat3(MODEL_MATRIX))) * NORMAL;
	wn = dot(wn_raw, wn_raw) > 1e-8 ? normalize(wn_raw) : vec3(0.0, 1.0, 0.0);
	smoulder = INSTANCE_CUSTOM.r;
}
void fragment() {
	float n = mfbm(lp * 3.0, 4);
	float g = mfbm(lp * 9.5 + 2.7, 3);
	ALBEDO = tint * (0.48 + 0.72 * n) * (0.82 + 0.36 * g);
	ROUGHNESS = clamp(0.92 - metal * 0.44 + (0.5 - g) * 0.16, 0.34, 0.96);
	METALLIC = metal * (0.65 + 0.35 * g);
	SPECULAR = mix(0.14, 0.36, metal);
	AO = mix(0.32, 0.78, n);
	AO_LIGHT_AFFECT = 0.0;
	vec3 nw = dot(wn, wn) > 1e-8 ? normalize(wn) : vec3(0.0, 1.0, 0.0);
	vec3 v_raw = CAMERA_POSITION_WORLD - wp;
	vec3 vw = dot(v_raw, v_raw) > 1e-8 ? normalize(v_raw) : vec3(0.0, 0.0, 1.0);
	vec3 l_raw = sun_pos - wp;
	vec3 lw = dot(l_raw, l_raw) > 1e-6 ? normalize(l_raw) : vec3(1.0, 0.0, 0.0);
	float fr = pow(max(1.0 - clamp(dot(nw, vw), 0.0, 1.0), 0.0), 2.6);
	float sun_arc = smoothstep(-0.22, 0.48, dot(nw, lw));
	vec3 sun_rim = rim_col * fr * (sun_arc * 0.88 + 0.12) * rim_strength;
	float e = smoulder * ember * smoothstep(0.58, 0.76, n) * (0.72 + 0.28 * sin(TIME * 1.1 + lp.x * 5.0));
	EMISSION = vec3(0.95, 0.30, 0.06) * e * 1.1 + sun_rim;
}
"""

# Thin glowing orbit lines round the Hollow Sun (a ring strip in the chart plane: UV.x across, UV.y along).
# bright: 0..1 for the brighter arcs drawn near the stops.
const ORBIT := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(0.6, 0.7, 0.9, 0.2);
uniform float ticks = 0.0;
uniform float fade_ends = 0.0;
void fragment() {
	float x = abs(UV.x - 0.5) * 2.0;
	float line = exp(-x * x * 9.0);
	float t = ticks > 0.5 ? (0.55 + 0.45 * step(0.5, fract(UV.y * ticks))) : 1.0;
	float ends = fade_ends > 0.5 ? smoothstep(0.0, 0.35, UV.y) * smoothstep(1.0, 0.65, UV.y) : 1.0;
	ALBEDO = col.rgb * line * col.a * t * ends;
}
"""

# A jump lane: a glowing ribbon in the chart plane (UV.x across, UV.y from start to end). A bright core, a soft halo,
# energy pulses flowing toward the destination when flow > 0, red chevrons into an elite or the flagship when hazard > 0.
const LANE := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(1.0);
uniform float flow = 0.0;
uniform float hazard = 0.0;
uniform float len = 20.0;
uniform float glow = 1.0;
void fragment() {
	float x = abs(UV.x - 0.5) * 2.0;
	float core = exp(-x * x * 140.0);
	float halo = exp(-x * x * 9.0) * 0.35 * glow;
	float y = UV.y * len;
	float pulse = 0.0;
	if (flow > 0.0) {
		float ph = fract(y / 5.0 - TIME * 0.9);
		pulse = smoothstep(0.0, 0.08, ph) * smoothstep(0.34, 0.08, ph) * flow;
	}
	float idle = 0.5 + 0.5 * smoothstep(0.0, 0.06, abs(fract(y / 9.0 - TIME * 0.12) - 0.5));
	vec3 c = col.rgb * (core * 1.5 + halo) * mix(idle, 1.0, flow) + col.rgb * pulse * (core * 2.5 + halo * 1.6);
	// hazard: red chevrons over the last third
	float hz = hazard * smoothstep(0.62, 0.7, UV.y);
	float chev = step(0.5, fract(y * 0.9 - x * 0.9 - TIME * 0.5)) * exp(-x * x * 5.0);
	c = mix(c, vec3(1.6, 0.28, 0.18) * (core * 1.4 + 0.45 * chev + halo), hz * 0.8);
	float ends = smoothstep(0.0, 0.04, UV.y) * smoothstep(1.0, 0.96, UV.y);
	ALBEDO = c * col.a * ends;
}
"""

# A route in the Briefing build (FINDINGS R165): one flat, solid line along the ribbon's centre, a fixed width on the screen
# (px is its half width in pixels), in exactly the colour it is given. No halo, no flow, no chevrons, and never brighter
# than its colour, so it cannot bloom.
const LANE_FLAT := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(1.0);
uniform float px = 0.6;
void fragment() {
	float d = abs(UV.x - 0.5) / max(fwidth(UV.x), 0.00001);
	float line = 1.0 - smoothstep(px - 0.5, px + 0.5, d);
	float ends = smoothstep(0.0, 0.02, UV.y) * smoothstep(1.0, 0.98, UV.y);
	ALBEDO = col.rgb;
	ALPHA = col.a * line * ends;
}
"""

# The ring round a stop, drawn on a flat quad: a crisp circle with tick marks, a faint fill, turning dashes when you can
# jump there (dash = 1), a soft pulse. r = ring radius as a fraction of the quad's half size.
const RING := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(1.0, 1.0, 1.0, 0.3);
uniform float r = 0.8;
uniform float dash = 0.0;
uniform float hot = 0.0;
uniform float fill = 0.0;
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float d = length(p);
	float ang = atan(p.y, p.x);
	float w = 0.018 + hot * 0.01;
	float ring = smoothstep(w, 0.0, abs(d - r));
	float seg = fract(ang / 6.28318 * 4.0);
	float outer = smoothstep(0.012, 0.0, abs(d - r - 0.1)) * step(abs(seg - 0.5), 0.22);
	float tick = smoothstep(0.03, 0.0, abs(fract(ang / 6.28318 * 24.0) - 0.5) - 0.44) * step(r - 0.07, d) * step(d, r - 0.025);
	float dsh = dash * step(0.5, fract(ang / 6.28318 * 18.0 - TIME * 0.25)) * smoothstep(0.016, 0.0, abs(d - r - 0.045));
	float inner = smoothstep(r, r * 0.2, d) * (0.06 + fill * 0.1);
	float dr9 = (d - r) / 0.09;
	float glow = exp(-(dr9 * dr9)) * (0.25 + hot * 0.4);
	float a = ring * 1.4 + tick * 0.6 + dsh * 1.5 + inner + glow + outer * 0.5 * (0.4 + hot);
	ALBEDO = col.rgb * a * col.a * 1.6;
}
"""

# A nebula pocket: soft clouds on camera-facing quads, value noise shaped, slowly churning; storm > 0 adds flickers.
const CLOUD := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + """
uniform vec3 a : source_color = vec3(0.35, 0.6, 1.0);
uniform vec3 b : source_color = vec3(0.7, 0.4, 1.0);
uniform float gain = 0.6;
uniform float seed = 0.0;
uniform float storm = 0.0;
uniform float storm_rate = 3.0;
uniform bool reduce_flashing = false;
uniform float oct = 4.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}
void fragment() {
	vec2 uv = UV - 0.5;
	float r = length(uv) * 2.0;
	int o = int(oct);
	vec3 p = vec3(uv * 2.4, seed + TIME * 0.02);
	float n = mfbm(p + mfbm(p * 1.7 + 2.0, o) * 0.9, o);
	float m = smoothstep(0.32, 0.8, n) * pow(clamp(1.0 - r, 0.0, 1.0), 1.6);
	vec3 c = mix(a, b, smoothstep(0.4, 0.8, n));
	float fl = 0.0;
	if (storm > 0.0 && !reduce_flashing) {
		float k = floor(TIME * storm_rate + seed * 7.0);
		fl = step(0.86, fract(sin(k * 12.9898 + seed) * 43758.5453)) * storm * smoothstep(0.55, 0.75, n);
	}
	ALBEDO = c * m * gain * (1.0 + fl * 3.0);
}
"""

# A faction halo on the chart plane round a rival's stop (and the flagship): a ring in the faction's light.
# look: 0 plain, 1 pulses in step (Hegemony), 2 a rainbow ring (Ithar crystal), 3 corona (Deathless).
const HALO := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + """
uniform vec4 col : source_color = vec4(1.0, 0.5, 0.2, 1.0);
uniform vec4 col2 : source_color = vec4(1.0, 0.8, 0.5, 1.0);
uniform float look = 0.0;
uniform float r = 0.85;
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float d = length(p);
	float ang = atan(p.y, p.x);
	float dr8 = (d - r) / 0.08;
	float band = smoothstep(0.03, 0.0, abs(d - r)) * 1.2 + exp(-(dr8 * dr8)) * 0.4;
	vec3 c = mix(col.rgb, col2.rgb, 0.5 + 0.5 * sin(ang * 3.0 + TIME * 0.4));
	if (look > 1.5 && look < 2.5) c = hue(ang / 6.28318 + TIME * 0.05) * 1.2;
	float pl = (look > 0.5 && look < 1.5) ? 0.65 + 0.45 * sin(TIME * 2.4) : 1.0;
	float seg = 0.75 + 0.25 * step(0.5, fract(ang / 6.28318 * 12.0 + TIME * 0.03));
	ALBEDO = c * band * pl * seg * col.a;
}
"""

# Faction territory: a soft wash of the enemy's light over the far end of the chart.
const TERR := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + """
uniform vec4 col : source_color = vec4(1.0);
void fragment() {
	vec2 uv = UV - 0.5;
	float r = length(uv) * 2.0;
	float n = mfbm(vec3(UV * 5.0, TIME * 0.01), 4);
	ALBEDO = col.rgb * col.a * pow(clamp(1.0 - r, 0.0, 1.0), 2.0) * (0.45 + 0.55 * n);
}
"""

# ---- The Hollow Sun as a black hole (R51 round 2, lore round 4): the same look as G4's dead-star board
# (godot/world/world_shaders.gd DISC, DISC_FRONT, LENS), with TIME in place of the battle's scene_t global.

# The accretion disc of the dead star. Opaque where dense, so the lens pass bends its far side over and under the
# shadow (the arc a real black hole shows); differential rotation, spiral turbulence, temperature falling outward,
# Doppler beaming (the side coming toward the camera brighter and bluer). r_in, r_out in the disc mesh's local units.
const BH_DISC := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + HS_SHARED.SHARED_COLOR_LIB + """
uniform float r_in = 1.0;
uniform float r_out = 3.0;
uniform float spin = 0.3;
uniform float gain = 1.0;
uniform float exposure_gain = 1.0;
uniform float front_cut = 0.0;
uniform vec3 hole_center = vec3(0.0);
varying vec3 vL;
varying vec3 vW;
void vertex() { vL = VERTEX; vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 q = vL.xz;
	float r = length(q);
	float u = clamp((r - r_in) / (r_out - r_in), 0.0, 1.0);
	float ang = atan(q.y, q.x);
	float w = spin / pow(max(r / r_in, 1.0), 1.5);
	float a2 = ang + TIME * w;
	float sp = mfbm2(vec2(a2 * 3.0 + log(r) * 6.0, r * 1.5), 5);
	float sp2 = mfbm2(vec2(a2 * 7.0 - log(r) * 4.0, r * 4.0 + 3.0), 5);
	float dens = smoothstep(0.0, 0.06, u) * (1.0 - smoothstep(0.7, 1.0, u)) * (0.55 + 0.7 * sp) * (0.75 + 0.45 * sp2);
	vec3 c = hs_blackbody_color(hs_plasma_temperature(u, sp, 1.0 - sp2, sp2)) * (2.6 - 2.0 * u);
	vec3 tang = normalize((MODEL_MATRIX * vec4(-q.y, 0.0, q.x, 0.0)).xyz);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	float dop = dot(tang, V);
	c = hs_apply_doppler(c, dop, 0.75);
	if (dens < 0.035) { discard; }
	ALBEDO = c * dens * gain;
	ALBEDO *= exposure_gain;
}
"""

# The near half of the disc again, added on top after the lens, so the half in front of the hole stays in front.
const BH_FRONT := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + HS_SHARED.SHARED_COLOR_LIB + """
uniform float r_in = 1.0;
uniform float r_out = 3.0;
uniform float spin = 0.3;
uniform float gain = 1.0;
uniform float exposure_gain = 1.0;
uniform vec3 hole_center = vec3(0.0);
varying vec3 vL;
varying vec3 vW;
void vertex() { vL = VERTEX; vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 q = vL.xz;
	float r = length(q);
	float u = clamp((r - r_in) / (r_out - r_in), 0.0, 1.0);
	float ang = atan(q.y, q.x);
	float w = spin / pow(max(r / r_in, 1.0), 1.5);
	float a2 = ang + TIME * w;
	float sp = mfbm2(vec2(a2 * 3.0 + log(r) * 6.0, r * 1.5), 5);
	float sp2 = mfbm2(vec2(a2 * 7.0 - log(r) * 4.0, r * 4.0 + 3.0), 5);
	float dens = smoothstep(0.0, 0.08, u) * (1.0 - smoothstep(0.75, 1.0, u)) * (0.45 + 0.75 * sp) * (0.7 + 0.5 * sp2);
	vec3 c = hs_blackbody_color(hs_plasma_temperature(u, sp, 1.0 - sp2, sp2)) * (2.4 - 1.8 * u);
	vec3 tang = normalize((MODEL_MATRIX * vec4(-q.y, 0.0, q.x, 0.0)).xyz);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	c = hs_apply_doppler(c, dot(tang, V), 0.75);
	vec3 toHole = hole_center - CAMERA_POSITION_WORLD;
	vec3 toFrag = vW - CAMERA_POSITION_WORLD;
	float front = smoothstep(0.0, 0.08 * length(toHole), length(toHole) - length(toFrag));
	ALBEDO = c * dens * gain * front * 0.9;
	ALBEDO *= exposure_gain;
}
"""

# Gravitational lensing on a camera-facing quad over the hole (G4's LENS): the picture behind the hole is pushed out
# round the Einstein ring and pulled in from the far side; inside the shadow nothing escapes, ringed by the photon ring.
# Only what lies behind the hole is bent (depth check), so the chart in front never moves.
const BH_LENS := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float r_shadow = 0.12;
uniform float r_einstein = 0.2;
uniform float photon = 1.0;
uniform vec3 ring_col = vec3(1.0, 0.8, 0.55);
varying vec2 vUv;
varying vec4 vCenterClip;
void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float half_size = length(MODEL_MATRIX[0].xyz);
	vec4 vp = VIEW_MATRIX * vec4(c, 1.0);
	vp.xy += VERTEX.xy * half_size * 2.0;
	POSITION = PROJECTION_MATRIX * vp;
	vCenterClip = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(c, 1.0));
	vUv = VERTEX.xy * 2.0;
}
void fragment() {
	float r = length(vUv);
	if (r > 1.0) { discard; }
	vec2 cs = vCenterClip.xy / vCenterClip.w * 0.5 + 0.5;
	vec2 d = SCREEN_UV - cs;
	float k = length(d) / max(r, 1e-4);
	vec2 dir = r > 1e-4 ? d / length(d) : vec2(0.0);
	float th = r;
	float re2 = r_einstein * r_einstein;
	float beta = th - re2 / max(th, 1e-3);
	float edge = smoothstep(1.0, 0.6, r);
	float b = mix(th, beta, edge);
	vec2 suv = cs + dir * b * k;
	float hole_z = -(VIEW_MATRIX * vec4((MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz, 1.0)).z;
	float dsrc = texture(depth_tex, suv).r;
	vec4 vsrc = INV_PROJECTION_MATRIX * vec4(suv * 2.0 - 1.0, dsrc, 1.0);
	float src_z = -vsrc.z / vsrc.w;
	if (src_z < hole_z * 0.98) { suv = SCREEN_UV + dir * 0.02 * edge; }
	vec3 col = textureLod(screen_tex, suv, 0.0).rgb;
	float me = (th - r_einstein) / (r_einstein * 0.35);
	float mag = 1.0 + 0.6 * exp(-(me * me)) * edge;
	col *= mag;
	float sh = smoothstep(r_shadow * 1.02, r_shadow * 0.98, th);
	float r1 = (th - r_shadow * 1.05) / (r_shadow * 0.035);
	float r2 = (th - r_shadow * 1.12) / (r_shadow * 0.08);
	float ring = exp(-(r1 * r1)) * photon;
	float ring2 = exp(-(r2 * r2)) * photon * 0.35;
	col = mix(col, vec3(0.0), sh) + ring_col * (ring * 6.0 + ring2 * 2.0) * (0.92 + 0.08 * sin(TIME * 0.7));
	ALBEDO = col;
	ALPHA = smoothstep(1.0, 0.85, r);
}
"""

# Low quality (no lens): a camera-facing black shadow disc with the photon ring and a faint lensed glow round it.
const BH_SHADOW := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float r_shadow = 0.5;
uniform vec3 ring_col = vec3(1.0, 0.8, 0.55);
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}
void fragment() {
	float th = length(UV - 0.5) * 2.0;
	float sh = smoothstep(r_shadow * 1.02, r_shadow * 0.98, th);
	float r1 = (th - r_shadow * 1.05) / (r_shadow * 0.035);
	float r2 = (th - r_shadow * 1.2) / (r_shadow * 0.15);
	float ring = exp(-(r1 * r1));
	float ring2 = exp(-(r2 * r2)) * 0.25;
	ALBEDO = ring_col * (ring * 6.0 + ring2 * 2.0) * (1.0 - sh);
	ALPHA = clamp(sh + ring + ring2, 0.0, 1.0);
}
"""

# ---- Stop objects at full finish (R51 round 2, Ryan: "the actual icons still look kind of low poly").
# Bump mapping without textures: the height is computed in the fragment and turned into a normal with screen-space
# derivatives (surface gradient), so every procedural part carries panel seams, grit and craters in its lighting.
const BUMP := """
vec3 bump_normal(vec3 n, vec3 pos, float h, float k) {
	vec3 dpdx = dFdx(pos); vec3 dpdy = dFdy(pos);
	float dhx = dFdx(h); float dhy = dFdy(h);
	vec3 r1 = cross(dpdy, n); vec3 r2 = cross(n, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dhx * r1 + dhy * r2);
	return normalize(abs(det) * n - grad * k);
}
"""

# Space hull plating for stations, gantries, docks, tenders and drones: panels in rows of varied widths on the face's
# main plane, recessed seams, a finer second panel layer, grime, a few accent panels in the faction colour, rows of lit
# windows. Lit by the Hollow Sun (PBR).
const HULL := """
shader_type spatial;
render_mode cull_back;
""" + NOISE + BUMP + """
uniform vec3 base : source_color = vec3(0.45, 0.47, 0.5);
uniform vec3 accent : source_color = vec3(0.3, 0.45, 0.7);
uniform vec3 win_col : source_color = vec3(1.0, 0.82, 0.55);
uniform float scale = 3.0;
uniform float windows = 0.12;
uniform float metal = 0.6;
uniform float glow = 0.0;
uniform float gain = 1.0;   // the brightness of its own light (windows, accent glow, rim): a stop further on is dimmer
varying vec3 lp;
varying vec3 ln;
void vertex() { lp = VERTEX; ln = NORMAL; }
vec2 puv(vec3 p, vec3 n) { vec3 a = abs(n); if (a.x > a.y && a.x > a.z) return p.zy; if (a.y > a.z) return p.xz; return p.xy; }
float panels(vec2 uv, out vec2 cell, out vec2 f) {
	float row = floor(uv.y);
	float w = 2.0 + floor(mh2(vec2(row, 7.7)) * 4.0);   // long plates (2 to 5 rows wide), not bricks
	vec2 q = vec2((uv.x + mh2(vec2(row, 3.1)) * w) / w, uv.y);
	cell = vec2(floor(q.x), row); f = fract(q);
	return min(min(f.x, 1.0 - f.x) * w, min(f.y, 1.0 - f.y));
}
void fragment() {
	vec2 uv = puv(lp, ln) * scale;
	vec2 c1; vec2 f1; float e1 = panels(uv, c1, f1);
	vec2 c2; vec2 f2; float e2 = panels(uv * 2.2 + 11.0, c2, f2);
	float h1 = mh2(c1 + 0.5); float h2 = mh2(c2 + 1.5);
	float seam = 1.0 - smoothstep(0.0, 0.022, e1);
	float seam2 = 1.0 - smoothstep(0.0, 0.03, e2);
	float grime = mfbm(lp * 2.2 + 4.0, 4);
	vec3 col = base * (0.78 + 0.32 * h1) * (0.9 + 0.2 * h2);
	col = mix(col, accent, step(0.95, h1) * 0.55);
	col *= 1.0 - seam * 0.32 - seam2 * 0.08;
	col *= 0.82 + 0.3 * grime;
	float ht = smoothstep(0.0, 0.022, e1) * 0.5 + smoothstep(0.0, 0.03, e2) * 0.2 + step(0.85, h2) * 0.06;   // flat panels, narrow grooves
	NORMAL = bump_normal(NORMAL, VERTEX, ht, 0.35);
	ALBEDO = col;
	METALLIC = metal * (0.5 + 0.5 * h1);
	float wear = mfbm(lp * 7.0 + 9.0, 4);   // scuffed and polished patches, so plates never read as one smooth plastic
	ROUGHNESS = clamp(0.42 + 0.3 * grime + 0.28 * (wear - 0.5) * 2.0 * 0.5 + seam * 0.2 + h2 * 0.12, 0.25, 0.95);
	// window strips in clusters: a run of lit slots along some plates, only where a slow noise says a deck is lived in
	float cluster = smoothstep(0.52, 0.62, mn3(lp * 1.3 + 3.7));
	float strip = step(abs(f1.y - 0.5), 0.06) * step(0.35, fract(f1.x * 7.0)) * step(0.08, f1.x) * step(f1.x, 0.92);
	float wmask = strip * cluster * step(1.0 - windows * 3.0, mh2(c1 + 7.3));
	// a warm rim from the Hollow Sun's disc, so the silhouette reads at full-map distance
	float fr = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.5);
	EMISSION = (win_col * wmask * 1.6 + accent * glow * (1.0 - seam) * 0.6 + vec3(1.0, 0.62, 0.34) * fr * 0.22) * gain;
}
"""

# Broken map wrecks reuse the plated hull shader (and sample real ship albedo textures when present),
# carrying warm directional Hollow Sun Fresnel rim lighting on cold dead steel (zero lit windows, zero embers),
# and when split, clipped along an asymmetric jagged oblique fracture plane in the hull's own normalized space
# so each torn section can drift, roll, pitch and yaw independently without looking evenly sliced in half.
static func dead_hull(split: bool) -> String:
	var code := HULL.replace("\r\n", "\n")
	var old_vert := "varying vec3 lp;\nvarying vec3 ln;\nvoid vertex() { lp = VERTEX; ln = NORMAL; }"
	var new_vert := """uniform sampler2D hull_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform float has_tex = 0.0;
uniform vec3 sun_pos = vec3(0.0);
uniform vec3 rim_col : source_color = vec3(1.0, 0.70, 0.34);
uniform float rim_strength = 0.0;
varying vec3 lp;
varying vec3 ln;
varying vec3 wp;
varying vec3 wn;
void vertex() {
	lp = VERTEX;
	ln = NORMAL;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn_raw = MODEL_NORMAL_MATRIX * NORMAL;
	wn = dot(wn_raw, wn_raw) > 1e-8 ? normalize(wn_raw) : vec3(0.0, 1.0, 0.0);
}""".replace("\r\n", "\n")
	code = code.replace(old_vert, new_vert)
	if split:
		code = code.replace("render_mode cull_back;", "render_mode cull_disabled;")
		code = code.replace("void fragment() {", """uniform float cut_side = 1.0;
uniform mat4 hull_inv = mat4(1.0);
uniform float cut_offset = 0.0;
uniform vec3 cut_dir = vec3(1.0, 0.0, 0.0);
uniform float cut_jag = 0.14;
uniform float cut_seed = 0.0;
void fragment() {
	vec3 world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 hp = (hull_inv * vec4(world, 1.0)).xyz;
	float jag = (mfbm(hp * 7.5 + vec3(cut_seed, cut_seed * 0.7, -cut_seed * 0.4), 3) - 0.5) * cut_jag;
	jag += (mn3(hp * 19.0 + vec3(cut_seed * 2.1, -cut_seed, cut_seed * 1.3)) - 0.5) * cut_jag * 0.45;
	float d_cut = (dot(hp, normalize(cut_dir)) - cut_offset + jag) * cut_side;
	if (d_cut < 0.0) discard;
""".replace("\r\n", "\n"))
	code = code.replace("	NORMAL = bump_normal(NORMAL, VERTEX, ht, 0.35);",
		"	NORMAL = bump_normal(NORMAL, VERTEX, ht, has_tex > 0.5 ? 0.12 : 0.35);")
	var old_albedo := "	ALBEDO = col;\n	METALLIC = metal * (0.5 + 0.5 * h1);"
	var new_albedo := """	vec3 hull_col = col;
	if (has_tex > 0.5) {
		vec3 tex_c = texture(hull_albedo, UV).rgb;
		hull_col = mix(tex_c * 0.48, base * 0.42, 0.22) * (0.74 + 0.40 * grime);
	}
	float edge_char = 0.0;
	ALBEDO = hull_col;
	METALLIC = metal * (0.45 + 0.45 * h1);
	SPECULAR = 0.24;""".replace("\r\n", "\n")
	if split:
		new_albedo = """	vec3 hull_col = col;
	if (has_tex > 0.5) {
		vec3 tex_c = texture(hull_albedo, UV).rgb;
		hull_col = mix(tex_c * 0.48, base * 0.42, 0.22) * (0.74 + 0.40 * grime);
	}
	float edge_char = 1.0 - smoothstep(0.0, 0.11, d_cut);
	hull_col *= mix(1.0, 0.22, edge_char);
	ALBEDO = hull_col;
	METALLIC = metal * (0.45 + 0.45 * h1) * (1.0 - edge_char * 0.75);
	SPECULAR = 0.24;""".replace("\r\n", "\n")
	code = code.replace(old_albedo, new_albedo)
	code = code.replace("	ROUGHNESS = clamp(0.42 + 0.3 * grime + 0.28 * (wear - 0.5) * 2.0 * 0.5 + seam * 0.2 + h2 * 0.12, 0.25, 0.95);",
		"	ROUGHNESS = clamp(mix(0.56 + 0.26 * grime + 0.22 * (wear - 0.5) + seam * 0.18 + h2 * 0.10, 0.96, edge_char), 0.38, 0.98);")
	var old_emit := ("""	// a warm rim from the Hollow Sun's disc, so the silhouette reads at full-map distance
	float fr = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.5);
	EMISSION = (win_col * wmask * 1.6 + accent * glow * (1.0 - seam) * 0.6 + vec3(1.0, 0.62, 0.34) * fr * 0.22) * gain;""").replace("\r\n", "\n")
	var back_block := ""
	if split:
		back_block = """	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
		ALBEDO *= 0.24;
		METALLIC = 0.08;
		ROUGHNESS = 0.96;
	}
"""
	var new_emit := (back_block + """	vec3 nw = (dot(wn, wn) > 1e-8 ? normalize(wn) : vec3(0.0, 1.0, 0.0)) * (FRONT_FACING ? 1.0 : -1.0);
	vec3 v_raw = CAMERA_POSITION_WORLD - wp;
	vec3 vw = dot(v_raw, v_raw) > 1e-8 ? normalize(v_raw) : vec3(0.0, 0.0, 1.0);
	vec3 l_raw = sun_pos - wp;
	vec3 lw = dot(l_raw, l_raw) > 1e-6 ? normalize(l_raw) : vec3(1.0, 0.0, 0.0);
	float ndv = clamp(dot(nw, vw), 0.0, 1.0);
	float fr = pow(max(1.0 - ndv, 0.0), 2.4);
	float sun_arc = smoothstep(-0.24, 0.46, dot(nw, lw));
	float sun_rim = fr * (sun_arc * 0.90 + 0.10) * (FRONT_FACING ? 1.0 : 0.25);
	EMISSION = rim_col * sun_rim * rim_strength;""").replace("\r\n", "\n")
	code = code.replace(old_emit, new_emit)
	return code.replace("\r\n", "\n")

# Issue 3114 Run 2/3: unshaded Hollow-Sun-grounded surface for the contested world landmark.
# Patches PLANET to give a crisp sunlit crescent facing sun_pos, warm twilight terminator scatter,
# deep shadowed night side melting into the sector nebula backdrop (neb_amb), sun-facing limb only,
# and physically integrated coastal/arterial night-side basins masked through the synchronized cloud deck.
static func briefing_world() -> String:
	var code := PLANET
	code = code.replace("render_mode shadows_disabled;", "render_mode unshaded, cull_back, shadows_disabled, fog_disabled;")
	code = code.replace("uniform float night = 1.0;", """uniform vec3 sun_col : source_color = vec3(1.0, 0.76, 0.54);
uniform vec3 neb_amb : source_color = vec3(0.08, 0.10, 0.16);
uniform float cloud_seed = 11.0;
uniform float cloud_cover = 0.48;
uniform float night = 0.26;
uniform float light = 1.65;""")
	code = code.replace("float cl = smoothstep(0.5, 0.75, mfbm(p * 3.2 + vec3(TIME * 0.004, 0.0, seed), o));", """float cn = mfbm(p * 3.0 + vec3(TIME * 0.006, 0.0, cloud_seed) + mfbm(p * 6.0 + cloud_seed, 3) * 0.5, q > 0.5 ? 5 : 3);
			float cl = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.25, cn);""")
	code = code.replace("""			col = mix(col, vec3(0.92), cl * 0.75);
			col = mix(col, vec3(0.95), smoothstep(0.78, 0.9, abs(p.y)));""", """			col = mix(col, vec3(0.26, 0.29, 0.33), cl * 0.62);""")
	code = code.replace("""	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
	float f = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float city_limb = smoothstep(0.12, 0.56, ndv);
	float halo_limb = smoothstep(0.06, 0.42, ndv);
	float clear_sky = 1.0 - smoothstep(0.16, 0.66, cloud_k);
	float halo_sky = 1.0 - smoothstep(0.40, 0.90, cloud_k) * 0.72;
	vec3 city_glow = vec3(1.0, 0.68, 0.34) * city * clear_sky * city_limb * 1.15 + vec3(0.84, 0.42, 0.14) * city_halo * halo_sky * halo_limb * 0.46;
	EMISSION = em * (0.35 + 0.65 * dark) + atmo * pow(f, 4.0) * 0.18 + city_glow * dark * night;""", """	vec3 N = normalize(wn);
	vec3 L_raw = sun_pos - wp;
	vec3 L = dot(L_raw, L_raw) > 1e-6 ? normalize(L_raw) : vec3(1.0, 0.0, 0.0);
	vec3 V = normalize(CAMERA_POSITION_WORLD - wp);
	float ndl = dot(N, L);
	float day = smoothstep(-0.14, 0.24, ndl);
	float lam = max(ndl, 0.0);
	float diff = mix(lam, day * lam + day * 0.05, 0.45);
	float tw = (ndl + 0.02) / 0.14;
	float twilight = exp(-(tw * tw)) * 0.18;
	vec3 lit = col * (diff * sun_col + twilight * mix(sun_col, vec3(1.0, 0.46, 0.18), 0.55));
	vec3 H_raw = L + V;
	vec3 H = dot(H_raw, H_raw) > 1e-6 ? normalize(H_raw) : N;
	float ocean_glint = pow(max(dot(N, H), 0.0), 48.0) * (1.0 - land_k) * (1.0 - cloud_k * 0.75) * day;
	lit += sun_col * ocean_glint * 0.12;
	vec3 night_floor = col * max(neb_amb, vec3(0.012, 0.016, 0.024)) * 0.10;
	float dark_side = 1.0 - smoothstep(-0.24, 0.02, ndl);
	float ndv = clamp(dot(N, V), 0.0, 1.0);
	float city_limb = smoothstep(0.12, 0.56, ndv);
	float halo_limb = smoothstep(0.06, 0.42, ndv);
	float clear_sky = 1.0 - smoothstep(0.16, 0.66, cloud_k);
	float halo_sky = 1.0 - smoothstep(0.40, 0.90, cloud_k) * 0.72;
	float under_cloud = smoothstep(0.14, 0.52, cloud_k) * (1.0 - smoothstep(0.56, 0.94, cloud_k)) * 0.32;
	vec3 city_core_col = vec3(1.0, 0.68, 0.34) * city * clear_sky * city_limb * 0.92;
	vec3 city_halo_col = vec3(0.84, 0.42, 0.14) * city_halo * (halo_sky * 0.38 + under_cloud) * halo_limb;
	vec3 cities = (city_core_col + city_halo_col) * dark_side * night;
	float fres = 1.0 - ndv;
	float sun_rim = smoothstep(-0.20, 0.42, ndl);
	vec3 limb = mix(atmo, sun_col, 0.32) * pow(max(fres, 0.0), 3.6) * sun_rim * 0.75;
	vec3 shadow_melt = neb_amb * pow(max(fres, 0.0), 4.5) * (1.0 - sun_rim) * 0.06;
	ALBEDO = (lit + night_floor + limb + shadow_melt + cities) * light;""")
	return code

# Sun-grounded cloud shell for the contested world landmark: patches CLOUDS to light strictly from sun_pos.
static func briefing_clouds() -> String:
	var code := CLOUDS
	code = code.replace("render_mode depth_draw_never, cull_back;", "render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;")
	code = code.replace("""uniform float q = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }""", """uniform float q = 1.0;
uniform vec3 sun_pos = vec3(0.0);
uniform vec3 sun_col : source_color = vec3(1.0, 0.76, 0.54);
uniform vec3 neb_amb : source_color = vec3(0.08, 0.10, 0.16);
uniform float light = 1.15;
varying vec3 lp;
varying vec3 wn;
varying vec3 wp;
void vertex() {
	lp = VERTEX;
	wn = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}""")
	code = code.replace("""	ALBEDO = vec3(0.95);
	ROUGHNESS = 0.9;
	ALPHA = c * 0.85;""", """	vec3 N = normalize(wn);
	vec3 L_raw = sun_pos - wp;
	vec3 L = dot(L_raw, L_raw) > 1e-6 ? normalize(L_raw) : vec3(1.0, 0.0, 0.0);
	float ndl = dot(N, L);
	float day = smoothstep(-0.12, 0.28, ndl);
	float lam = max(ndl, 0.0);
	vec3 day_col = vec3(0.32, 0.34, 0.37) * sun_col * (0.06 + 0.94 * lam) * day;
	vec3 night_col = max(neb_amb, vec3(0.01, 0.014, 0.02)) * 0.045;
	ALBEDO = (day_col + night_col) * light;
	ALPHA = c * mix(0.55, 0.74, day);""")
	return code

static func hollow_rock() -> String:
	var code := ROCK_HI.replace("render_mode cull_back;", "render_mode cull_disabled;")
	code = code.replace("void fragment() {", """
void fragment() {
	float bore_jag = (mfbm(lp * 6.5 + vec3(1.7, -2.3, 0.9), 3) - 0.5) * 0.075;
	if (length(lp.xz) < 0.25 + bore_jag) discard;
""")
	code = code.replace("	EMISSION = vec3(0.0);", """	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
		ALBEDO *= 0.26;
		ROUGHNESS = 0.96;
		METALLIC = 0.02;
	}
	EMISSION = vec3(0.0);""")
	return code

# Solar arrays: dark blue cells in a silver grid, a glossy sheen.
const SOLAR := """
shader_type spatial;
""" + NOISE + """
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	vec2 g = abs(fract(UV * vec2(18.0, 6.0)) - 0.5);
	float grid = smoothstep(0.44, 0.48, max(g.x, g.y));
	vec3 cellc = vec3(0.04, 0.07, 0.16) * (0.85 + 0.3 * mh2(floor(UV * vec2(18.0, 6.0))));
	ALBEDO = mix(cellc, vec3(0.62, 0.64, 0.68), grid);
	METALLIC = mix(0.3, 0.9, grid);
	ROUGHNESS = mix(0.15, 0.4, grid);
}
"""

# Heat radiators: dark fins whose cores glow a dull ember from the heat they shed.
const RADIATOR := """
shader_type spatial;
""" + NOISE + BUMP + """
uniform vec3 heat : source_color = vec3(1.0, 0.38, 0.12);
uniform float gain = 1.0;
void fragment() {
	float fins = abs(fract(UV.x * 14.0) - 0.5);
	float ht = smoothstep(0.1, 0.35, fins);
	NORMAL = bump_normal(NORMAL, VERTEX, ht, 0.6);
	ALBEDO = vec3(0.12, 0.11, 0.11);
	METALLIC = 0.7; ROUGHNESS = 0.5;
	float core = smoothstep(0.5, 0.0, abs(UV.y - 0.5)) * (1.0 - ht * 0.5);
	EMISSION = heat * core * gain * (0.75 + 0.25 * sin(TIME * 0.5 + UV.x * 3.0));
}
"""

# Asteroid rock at full finish: angular mineral ridges, hairline cracks and pitted rock bump over scanned/faceted
# asteroid geometry (COLOR.r = cavity AO, COLOR.b = ridge convexity, COLOR.a = mineral patch). Dark space contrast lit by
# the Hollow Sun without flat clay rim wash. kind 0 carbonaceous-silicate stone, 1 nickel-iron, 2 dusty frost.
const ROCK_HI := """
shader_type spatial;
render_mode cull_back;
""" + NOISE + BUMP + """
uniform vec3 tint : source_color = vec3(0.24, 0.20, 0.17);
uniform float kind = 0.0;
uniform float q = 1.0;
varying vec3 lp;
varying vec4 vc;
void vertex() { lp = VERTEX; vc = COLOR; }
void fragment() {
	int o = q > 0.5 ? 5 : 3;
	bool is_ice = kind > 1.5;
	bool is_iron = kind > 0.5 && kind < 1.5;
	float cav = clamp(vc.r, 0.0, 1.0);
	float facet = clamp(vc.b, 0.0, 1.0);
	float patchv = clamp(vc.a, 0.0, 1.0);
	float dust = mfbm(lp * 3.4 + 2.1, o);
	float grit = mfbm(lp * 7.2 + 0.7, o);
	float ridge_n = 1.0 - abs(mfbm(lp * 5.2 + 1.3, o) * 2.0 - 1.0);
	float crack = smoothstep(0.92, 0.985, 1.0 - abs(mfbm(lp * 9.5 + 3.7, 3) * 2.0 - 1.0));
	float fresh_edge = clamp(facet * 0.82 + smoothstep(0.62, 0.84, ridge_n) * 0.28, 0.0, 1.0);
	vec3 col = tint * mix(0.76, 1.22, patchv) * (0.64 + 0.52 * dust) * (0.86 + 0.24 * grit);
	col *= mix(0.42, 1.0, cav);
	if (is_ice) {
		float frost = clamp(smoothstep(0.18, 0.72, fresh_edge) * (0.62 + 0.38 * dust), 0.0, 1.0);
		col = mix(col * 0.78, vec3(0.42, 0.48, 0.56) * (0.75 + 0.35 * grit), frost * 0.72);
	} else if (is_iron) {
		float glint_m = clamp(smoothstep(0.56, 0.92, fresh_edge) + smoothstep(0.70, 0.86, grit) * 0.20, 0.0, 1.0);
		col = mix(col * 0.85, vec3(0.36, 0.34, 0.32) * (0.82 + 0.30 * grit), glint_m * 0.75);
	} else {
		col = mix(col, tint * 1.48 * (0.85 + 0.25 * grit), smoothstep(0.42, 0.94, fresh_edge) * 0.55);
	}
	col *= 1.0 - crack * 0.46;
	float ht = ridge_n * 0.42 + grit * 0.32 + dust * 0.24 - crack * 0.28;
	NORMAL = bump_normal(NORMAL, VERTEX, ht, q > 0.5 ? 0.62 : 0.36);
	ALBEDO = col;
	float iron_k = clamp(smoothstep(0.58, 0.92, fresh_edge), 0.0, 1.0);
	METALLIC = is_iron ? mix(0.14, 0.76, iron_k) : 0.04;
	ROUGHNESS = is_ice ? mix(0.84, 0.52, smoothstep(0.35, 0.85, fresh_edge)) : (is_iron ? mix(0.86, 0.38, iron_k) : clamp(0.92 - fresh_edge * 0.08, 0.80, 0.96));
	SPECULAR = is_ice ? 0.38 : (is_iron ? 0.34 : 0.14);
	AO = mix(0.24, 0.74, cav);
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = vec3(0.0);
}
"""

# A planet's cloud layer: a slightly larger shell, clouds drifting, lit by the sun, transparent between.
const CLOUDS := """
shader_type spatial;
render_mode depth_draw_never, cull_back;
""" + NOISE + """
uniform float cover = 0.5;
uniform float seed = 0.0;
uniform float q = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	vec3 p = normalize(lp);
	int o = q > 0.5 ? 5 : 3;
	float n = mfbm(p * 3.0 + vec3(TIME * 0.006, 0.0, seed) + mfbm(p * 6.0 + seed, 3) * 0.5, o);
	float c = smoothstep(1.0 - cover, 1.0 - cover + 0.25, n);
	ALBEDO = vec3(0.95);
	ROUGHNESS = 0.9;
	ALPHA = c * 0.85;
}
"""

# The lensed image of the disc's far side, drawn on a camera-facing quad behind the shadow: the glowing arc that wraps
# over the top of the shadow and the thinner one under it (brightest above and below, fading where the disc itself
# passes at the sides), the disc's own colours and spin, then the thin bright photon ring at the shadow's edge. No
# screen copy, so nothing on the chart is ever bent and there are no seams at any camera angle. r_shadow is the
# shadow radius as a fraction of the quad's half size.
const BH_LENSED := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + NOISE + HS_SHARED.SHARED_COLOR_LIB + """
uniform float r_shadow = 0.25;
uniform float gain = 1.0;
uniform float exposure_gain = 1.0;
uniform float spin = 0.3;
uniform float use_local_t = 0.0;
uniform float local_t = 0.0;
uniform float tilt_dir = 0.0;   // screen angle of the disc's long axis (radians); arcs sit across it
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	p.y = -p.y;
	float th = length(p) / r_shadow;          // in shadow radii
	float ang = atan(p.y, p.x) - tilt_dir;
	float across = abs(sin(ang));               // 1 above and below the disc's line, 0 along it
	// the upper arc is the big lensed image of the far side, the lower one a thinner secondary image
	float up = step(0.0, sin(ang));
	float w_out = mix(1.32, 1.44, up);   // a defined band, not a halo (NASA Goddard 2019: thin arcs hugging the shadow)
	float band = smoothstep(1.035, 1.06, th) * (1.0 - smoothstep(w_out - 0.06, w_out, th));
	float u = clamp((th - 1.05) / (w_out - 1.05), 0.0, 1.0);
	float t = use_local_t > 0.5 ? local_t : TIME;
	float a2 = ang * 3.0 + t * spin * 2.0;
	float sp = mfbm2(vec2(a2 * 4.0 + log(max(th, 1.0)) * 8.0, th * 7.0), 4);   // streaks along the arc, like the disc's own
	vec3 c = hs_blackbody_color(hs_plasma_temperature(u, sp, 1.0 - sp, 0.35)) * (2.2 - 1.6 * u);
	// the lower arc (the far side seen under the shadow) is thinner and a little fainter than the upper one
	float arc = band * pow(across, 0.8) * (0.45 + 0.8 * sp) * mix(1.0, 1.0, up) * 0.95;   // the lower arc as strong as the upper, so it reads at full-map zoom
	// Doppler beaming: shared law with the battle sky Hollow Sun
	float beam = cos(ang + tilt_dir);
	c = hs_apply_doppler(c, beam, 0.52);
	// the photon ring: thin, sharp, hugging the shadow, pixel-aware via fwidth so it stays crisp at 4K
	float rw = max(fwidth(th) * 1.1, 0.011);
	float ring = hs_photon_ring_profile(th - 1.02, rw, max(rw * 4.5, 0.05)) * 3.2 * (0.011 / rw) * (1.0 + 0.25 * beam)
		* hs_ring_structure(mix(0.5, sp, 1.0 - smoothstep(0.02, 0.08, rw)));
	ALBEDO = (c * arc + vec3(1.0, 0.88, 0.68) * ring) * gain;
	ALBEDO *= exposure_gain;
}
"""

# The threat marker over a fight (R51 round 3, replaces the lit gem): a crisp holographic diamond outline in the
# danger band's colour, an inner pip in the enemy faction's light, corner ticks, a scan line sweeping down it and a
# soft pulse ring going out. elite draws a second outline and a gold crown bar. Camera-facing.
const THREAT := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(0.5, 0.86, 0.42, 1.0);
uniform vec4 fac : source_color = vec4(1.0, 0.5, 0.2, 1.0);
uniform float elite = 0.0;
uniform float dim = 1.0;
uniform float phase = 0.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}
float line(float d, float w) { float aa = fwidth(d) * 1.2; return 1.0 - smoothstep(w - aa, w + aa, abs(d)); }
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	p.y *= 0.8;
	float dm = abs(p.x) + abs(p.y);                     // diamond distance
	float t = TIME + phase;
	float o1 = line(dm - 0.62, 0.035);
	float o2 = elite * line(dm - 0.76, 0.022);
	float fillv = (1.0 - smoothstep(0.55, 0.62, dm)) * 0.045;
	float pip = 1.0 - smoothstep(0.16, 0.2, dm);
	// corner ticks just outside the outline, on the four points
	float ticks = 0.0;
	ticks += line(abs(p.y), 0.02) * step(0.7, abs(p.x)) * step(abs(p.x), 0.86);
	ticks += line(abs(p.x), 0.02) * step(0.7, abs(p.y)) * step(abs(p.y), 0.86);
	// scan line sweeping down inside the diamond
	float sy = 0.62 - fract(t * 0.45) * 1.24;
	float scan = line(p.y - sy, 0.012) * (1.0 - smoothstep(0.58, 0.62, dm)) * 0.9;
	// pulse ring going out
	float pr = 0.62 + fract(t * 0.6) * 0.38;
	float pulse = line(dm - pr, 0.018) * (1.0 - fract(t * 0.6)) * 0.7;
	// gold crown bar for an elite
	float crown = elite * line(p.y - 0.86, 0.025) * step(abs(p.x), 0.3);
	vec3 c = col.rgb * (o1 * 2.2 + fillv + ticks * 1.2 + scan + pulse) + fac.rgb * pip * 1.8 + vec3(1.0, 0.78, 0.35) * (o2 * 1.8 + crown * 2.2);
	ALBEDO = c * dim;
}
"""
