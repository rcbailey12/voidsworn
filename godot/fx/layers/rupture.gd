extends RefCounted
# Refs #2827. Common material and placement for the Chorus wound, tear and wet ejecta.
const LOOK := preload("res://fx/faction_look.gd")
const SWITCH := preload("res://fx/fx_layers.gd")
const DIR := "res://fx/atlases/death/chorus/"
const MAPS := {
	"tissue_tear": ["atlas", "flow", "thickness"],
	"ichor_jet": ["atlas", "flow", "thickness", "normal_map"],
	"wound_lip": ["atlas", "normal_map", "roughness_map"],
}
const FILES := {"atlas": "color", "flow": "flow", "thickness": "thickness",
	"normal_map": "normal", "roughness_map": "roughness"}
const CHITIN_KIT := "res://fx/munition_bodies/chorus_bolt.glb"
const CHITIN_PART := "chorus_bolt_spur_chitin"
const SCUTE_PART := "chorus_bolt_body_chitin"
const MAX_HULL_POCKETS := 4
# Issue 3019: the heavy wound's mouth radius as a share of its grid side, and the bowl and rim as shares of that radius.
const MOUTH_SHARE := 0.28
const BOWL_DEPTH := 0.55
# Issue 3019 run 2: the bowl's top wall stands this far below the skin (a share of the radius), and the bowl's rim is
# tucked under the intact skin at this share of the bowl depth, out to RIM_OUT radii, so no bowl face lies on the skin.
const RIM_HEIGHT := 0.02
const TUCK := 0.30
const RIM_OUT := 1.18

# The same flesh ramp on the wound, flying tissue and split faces. Pigments are linear.
const TISSUE := """
vec3 tissue_albedo(vec3 deep, vec3 rim, float edge, float grain) {
	float blend = clamp(edge * 0.76 + grain * 0.30, 0.0, 1.0);
	return mix(deep, rim, blend) * mix(0.67, 1.04, grain);
}
"""

# R544/R546: one section finish for kit rooms, caps, liners and debris. The caller supplies
# the visible mesh role and the actual distance behind its opening, not a second palette.
const SECTION_UNIFORMS := """
uniform mat3 interior_roles;
uniform mat3 interior_cut;
uniform mat3 interior_hardware;
uniform float interior_light_depth;
uniform vec3 interior_light;
uniform mat3 interior_prism;
uniform float interior_roughness = 0.6;
uniform float interior_wall_max = 0.11;
"""
const SECTION_DEPTH := """
instance uniform vec4 rupture_depth_plane : instance_index(15) = vec4(0.0);
"""
const SECTION := """
float section_depth(vec4 plane, vec3 p, float fallback) {
	return dot(plane.xyz, plane.xyz) > 0.0 ? clamp(dot(plane, vec4(p, 1.0)), 0.0, 1.0) : fallback;
}
// Roles 0 liner, 1 deck, 2 frame, 3 cut edge. No projected structure: the cut and kit meshes supply it.
vec3 section_colour(vec3 p, float depth, int role, mat3 roles, mat3 cut, float light_bias,
		float wall_max, out vec4 finish) {
	float mottle = 0.5 + 0.5 * sin(dot(p, vec3(0.47, 0.83, 0.62)) + depth * 1.7)
		* sin(dot(p, vec3(-0.91, 0.38, 0.54)));
	bool edge = role == 3;
	float occlusion = mix(1.0, 0.43, depth);
	float tint = (0.08 + 0.26 * mottle) * (1.0 - smoothstep(0.10, 0.75, depth));
	vec3 pigment = edge ? mix(cut[2], cut[1], 0.33 + mottle * 0.24)
		: mix(roles[min(role, 2)], cut[2], tint);
	pigment *= (0.88 + 0.20 * mottle) * (role == 0 ? 0.34 : 1.0) * mix(0.45, 1.0, occlusion);
	float mean_rgb = dot(pigment, vec3(0.333333));
	pigment *= mean_rgb > wall_max ? wall_max / mean_rgb : 1.0;
	float light_depth = mix(1.0, light_bias < 0.0 ? 1.0 - depth : depth, abs(light_bias));
	finish = vec4(occlusion, mottle, light_depth, 1.0 - occlusion);
	return pigment;
}
vec3 section_prism(vec3 p, float depth, float sheen, mat3 tints) {
	float wave = 0.5 + 0.5 * sin(p.x * 2.4 + p.y * 1.6 + depth * 8.2);
	vec3 a = mix(tints[0], tints[1], wave);
	vec3 b = mix(tints[1], tints[2], wave);
	return mix(vec3(1.0), mix(a, b, depth), 0.28 + sheen * 0.35);
}
vec3 section_light(vec3 light, float mask, float strength) {
	return min(light * mask * strength, vec3(0.25));
}
"""

# A common wet finish for exposed kit interiors and the backing visible between them.
const INTERIOR_TISSUE := """
vec3 tissue_structure(vec3 p) {
	float swell = sin(dot(p, vec3(3.7, 1.9, 4.3))) * sin(dot(p, vec3(-2.3, 4.7, 3.1)) + 1.7);
	float bend = sin(p.y * 4.2 + p.z * 3.1) * 1.55 + swell * 1.7;
	float fold = 0.5 + 0.5 * sin(dot(p, vec3(15.0, 23.0, 9.0)) + bend);
	float channel = abs(sin(dot(p, vec3(4.5, -8.0, 6.7)) + bend));
	float aa = clamp(fwidth(channel), 0.012, 0.17);
	float vessel = 1.0 - smoothstep(0.10, 0.13 + aa, channel);
	return vec3(fold, vessel, smoothstep(0.30, 0.80, swell));
}
float tissue_occlusion(float depth, float folds) {
	return mix(0.98, 0.46, depth) * mix(0.62, 1.0, folds);
}
"""

const CHITIN := """
shader_type spatial;
render_mode shadows_disabled;
global uniform float scene_t;
uniform sampler2D chitin_map : source_color, filter_linear_mipmap;
uniform sampler2D hull_paint : source_color, hint_default_white, filter_linear_mipmap;
uniform vec3 paint_tint;
uniform vec2 paint_uv;
uniform vec2 paint_u;
uniform vec2 paint_v;
uniform bool painted = false;
uniform vec3 piece_scale = vec3(1.0);
uniform vec3 pigment;
uniform vec3 velocity;
uniform vec3 center;
uniform float born;
uniform float lifetime = 1.0;
uniform bool strut = false;
// Issue 3019 run 4: a thrown piece is broken, not a smooth stamped oval. Four seeded planes across its broad face chop
// its outline into a torn polygon (run 3's flattened ovoid scutes read as brown coins, Neon look r3).
uniform float jag = 0.0;
uniform float piece_seed = 0.0;
uniform vec3 half_size = vec3(1.0);

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
	float a = strut ? 0.0 : age * 5.7;
	mat3 spin = mat3(vec3(cos(a), 0.0, sin(a)), vec3(0.0, 1.0, 0.0), vec3(-sin(a), 0.0, cos(a)));
	vec3 p = VERTEX - center;
	if (jag > 0.0 && !strut) {
		vec3 q = p / max(half_size, vec3(1e-4));
		for (int k = 0; k < 4; k++) {
			float ang = piece_seed * 6.17 + float(k) * 2.39996 + 0.6 * sin(piece_seed * 3.1 + float(k));
			vec3 cut_n = normalize(vec3(0.22 * sin(ang * 1.7 + piece_seed), cos(ang), sin(ang)));
			float reach = mix(0.30, 0.72, fract(sin(piece_seed * 12.9898 + float(k) * 78.233) * 43758.5453));
			float over = dot(q, cut_n) - reach;
			if (over > 0.0) {
				q -= cut_n * over * jag;
				NORMAL = normalize(mix(NORMAL, cut_n / max(half_size, vec3(1e-4)), jag));
			}
		}
		p = q * half_size;
	}
	if (strut) {
		// The kit spur spans local Z. Place that span along the torn face tangent (local X).
		p = vec3(p.z, p.y, -p.x);
		NORMAL = vec3(NORMAL.z, NORMAL.y, -NORMAL.x);
	}
	VERTEX = spin * (p * piece_scale) + inverse(mat3(MODEL_MATRIX)) * velocity * age;
	NORMAL = spin * (NORMAL / piece_scale);
}

void fragment() {
	if (scene_t < born) { discard; }
	vec3 colour = texture(chitin_map, UV).rgb;
	float grain = sqrt(dot(colour, vec3(0.2126, 0.7152, 0.0722)));
	ALBEDO = pigment * mix(0.32, 1.06, grain);
	if (painted) {
		vec2 patch = paint_uv + (UV.x - 0.5) * paint_u + (UV.y - 0.5) * paint_v;
		vec3 hull = texture(hull_paint, patch).rgb * paint_tint;
		// Keep a torn dark edge even when the source lies beside a bright fitting.
		ALBEDO = mix(ALBEDO, min(hull, vec3(0.12, 0.080, 0.047)) * mix(0.52, 1.0, grain), 0.70);
	}
	ROUGHNESS = mix(0.52, 0.44, grain);
	SPECULAR = 0.18;
	EMISSION = vec3(0.0);
}
"""

const SURFACE := """
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, shadows_disabled;
global uniform float scene_t;
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
#if defined(LIP) || defined(ICHOR)
uniform sampler2D normal_map : hint_normal, filter_linear, repeat_disable;
#endif
#ifdef LIP
uniform sampler2D roughness_map : filter_linear, repeat_disable;
#else
uniform sampler2D flow : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
#endif
uniform vec3 pigment;
uniform float born;
uniform float lifetime = 1.0;
uniform vec3 velocity;
uniform float specular_level = 0.45;
uniform float surface_roughness = 0.32;
uniform float first_frame = 0.0;
uniform float last_frame = 15.0;
""" + TISSUE + """
uniform vec3 tissue_edge;
uniform vec3 scute;
uniform float patch_seed;

#ifdef GASH
// Issue 3019: the heavy wound is a bowl cut into the carapace, not a lump laid on it. The hull's own damage
// shader discards its skin inside the same mouth (fx_hull fx_mouth_edge, shape 0, the same radius and phases),
// so the ship's own skin is the lip and this grid is the floor and torn rim below and around it.
uniform vec4 mouth_shape = vec4(1.0, 0.0, 0.0, 0.0);   // mouth radius in local units, then the hull's three phases
uniform float bowl_depth = 0.4;
uniform float rim_height = 0.01;   // how far the torn wall's top stands below the skin
uniform float tuck_share = 0.3;    // the rim's depth under the intact skin, as a share of bowl_depth
uniform float rim_out = 1.18;      // the tucked rim's outer edge in mouth radii
uniform vec4 rupture_depth_plane;
uniform vec3 pocket_ichor;
// Issue 3019 run 6: each heavy wound is its own (Ryan Dec 6: "more variation or detail"). Seeded per hit in scorch.gd.
uniform float lip_curl = 1.0;      // how far the torn plates of the wall stand up and lobe
uniform float fibre_count = 16.0;  // muscle bundles round the wall
uniform float sac_count = 3.0;     // sac pockets in the floor
uniform vec3 wound_muscle;         // the fibrous muscle layer under the shell (the kit's tendon role)
varying vec3 pocket_p;
varying float pocket_r;
varying float pocket_depth;
varying float pocket_strand;       // 1 on a torn sinew strand across the opening
varying float strand_u;
float mouth_radius(vec2 q) {
	float a = length(q) > 0.00001 ? atan(q.y, q.x) : 0.0;
	return mouth_shape.x * (1.0 + 0.16 * sin(3.0 * a + mouth_shape.y) + 0.09 * sin(5.0 * a + mouth_shape.z)
		+ 0.05 * sin(9.0 * a + mouth_shape.w));
}
// Broken scute plates round the rim: smooth lobes in angle, never a sawtooth crease.
float rim_tooth(vec2 q) {
	float a = length(q) > 0.00001 ? atan(q.y, q.x) : 0.0;
	return 0.5 + (0.36 * sin(7.0 * a + patch_seed) + 0.10 * sin(13.0 * a - 1.7 * patch_seed)) * min(lip_curl, 1.35);
}
// Run 6: small sac pockets swelling from the floor, placed and sized by the hit's seed.
float sacs(vec2 u) {
	float s = 0.0;
	for (int k = 0; k < 5; k++) {
		if (float(k) >= sac_count) { break; }
		float h = fract(sin(float(k) * 7.31 + patch_seed * 3.7) * 43758.5453);
		float a = patch_seed * 1.7 + float(k) * 2.39996 + h;
		vec2 c = vec2(cos(a), sin(a)) * mix(0.26, 0.60, fract(h * 13.1));
		float rad = mix(0.07, 0.13, fract(h * 29.7));
		vec2 d = u - c;
		s = max(s, exp(-dot(d, d) / (rad * rad)));
	}
	return s;
}
// Run 6: muscle bundles running down the wall from the shell to the floor membrane.
float bundles(vec2 u) {
	float a = atan(u.y, u.x);
	float rr = length(u);
	return sin(a * fibre_count + 2.2 * sin(rr * 6.0 + patch_seed) + patch_seed);
}
// Issue 3019 run 2: depth under the skin. A rounded floor rises to the torn wall, whose top stands just below the
// skin inside the mouth (the hull cuts its skin there); past the mouth the bowl tucks under the intact skin, never on it.
// The hull's own skin, darkened at its edge, is the lip: nothing is drawn over intact plating.
float wound_height(vec2 q) {
	float rr = length(q) / max(mouth_radius(q), 0.0001);
	float base = -bowl_depth * mix(1.0, tuck_share, smoothstep(0.18, 0.86, rr));
	float wall = smoothstep(0.76, 0.89, rr) * (1.0 - smoothstep(0.93, 1.0, rr));
	// Run 6: fibrous muscle bundles ridge the slope and sacs swell from the floor, all well under the skin.
	vec2 u = q / max(mouth_shape.x, 0.0001);
	float slope_band = smoothstep(0.30, 0.48, rr) * (1.0 - smoothstep(0.70, 0.80, rr));
	base += bowl_depth * (0.045 * bundles(u) * slope_band + 0.12 * sacs(u) * (1.0 - smoothstep(0.55, 0.75, rr)));
	return mix(base, -rim_height * mix(0.6, 1.6, rim_tooth(q)), wall);
}
""" + INTERIOR_TISSUE + """
#endif

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
#ifdef GASH
	// The grid is centred on the contact; local XY is the hull mouth's own tangent frame.
	vec2 q = VERTEX.xy;
	pocket_strand = COLOR.g;
	strand_u = UV.x;
	if (COLOR.g > 0.5) {
		// Run 6: a torn sinew strand is already placed under the skin (rupture.gd _strands). It hangs and sways a little;
		// COLOR.b is how free this point is, COLOR.a its phase.
		VERTEX.z -= COLOR.b * mouth_shape.x * 0.025 * (1.0 + sin(scene_t * 2.1 + COLOR.a * 6.2831853));
		pocket_r = length(q) / max(mouth_radius(q), 0.0001);
		pocket_depth = 0.5;
		pocket_p = vec3(q / max(mouth_shape.x, 0.0001), -0.5);
	} else {
		float e = mouth_shape.x * 0.05;
		float h = wound_height(q);
		vec2 slope = vec2(wound_height(q + vec2(e, 0.0)) - wound_height(q - vec2(e, 0.0)),
			wound_height(q + vec2(0.0, e)) - wound_height(q - vec2(0.0, e))) / (2.0 * e);
		VERTEX.z += h;
		// Smooth normals: the fitted skin normal tilted by the wound's own slope.
		NORMAL = normalize(NORMAL + vec3(-slope, 0.0));
		pocket_r = length(q) / max(mouth_radius(q), 0.0001);
		pocket_depth = clamp(-h / max(bowl_depth, 0.0001), 0.0, 1.0);
		pocket_p = vec3(q / max(mouth_shape.x, 0.0001), -pocket_depth);
	}
#endif
#ifndef LIP
	// Roll the ribbon about its long axis so it stays legible without moving its root or aim.
	vec3 eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	vec2 side = vec2(eye.z, -eye.y);
	if (dot(side, side) > 0.0001) {
		side = normalize(side);
		VERTEX.yz = side * VERTEX.y;
		NORMAL = vec3(0.0, -side.y, side.x);
#ifdef ICHOR
		TANGENT = vec3(1.0, 0.0, 0.0);
		BINORMAL = vec3(0.0, side);
#endif
	}
#endif
	VERTEX += inverse(mat3(MODEL_MATRIX)) * velocity * age;
}

void fragment() {
	float t = clamp((scene_t - born) / lifetime, 0.0, 1.0);
	float frame = mix(first_frame, last_frame, t);
	float i = floor(frame);
	float j = min(i + 1.0, last_frame);
	vec2 texel = 2.0 / vec2(textureSize(atlas, 0));
	vec2 uv = mix(texel, vec2(1.0) - texel, UV);
	vec2 tile_a = vec2(mod(i, 4.0), floor(i / 4.0));
	vec2 tile_b = vec2(mod(j, 4.0), floor(j / 4.0));
	vec2 a = (tile_a + uv) * 0.25;
	vec2 b = (tile_b + uv) * 0.25;
	float sub = fract(frame);
#ifndef LIP
	vec2 motion = (texture(flow, a).rg * 2.0 - 1.0) * (32.0 / 255.0);
	a = (tile_a + clamp(uv - motion * sub, texel, vec2(1.0) - texel)) * 0.25;
	b = (tile_b + clamp(uv + motion * (1.0 - sub), texel, vec2(1.0) - texel)) * 0.25;
	float depth = mix(texture(thickness, a).r, texture(thickness, b).r, sub);
	ROUGHNESS = surface_roughness + 0.14 * (1.0 - depth);
#else
	NORMAL_MAP = mix(texture(normal_map, a).rgb, texture(normal_map, b).rgb, sub);
	ROUGHNESS = mix(texture(roughness_map, a).r, texture(roughness_map, b).r, sub);
#endif
	vec4 body = mix(texture(atlas, a), texture(atlas, b), sub);
#ifdef ICHOR
	if (scene_t < born || body.a < 0.008) { discard; }
	NORMAL_MAP = mix(texture(normal_map, a).rgb, texture(normal_map, b).rgb, sub);
	NORMAL_MAP_DEPTH = 0.85;
	// Dark, thick cores and thinner amber edges. The baked key keeps the droplet readable
	// off-axis, while the curved normals pick up specular light from the actual battle.
	float thin = 1.0 - smoothstep(0.03, 0.7, depth);
	float flight = smoothstep(0.32, 0.98, UV.x);
	// Issue 3019 run 4: the bake's droplets are round. Its thin edges were tinted amber and faded softly, so they read as
	// soft glowing amber orbs on the split lip (Neon look r3). The edges are now darker than the core, not lighter, and
	// a seeded ripple tears each droplet's outline, so the spill reads as ragged wet splashes.
	// Run 5: that ripple was coarse (9 x 5 cells per card) and the alpha cut hard, so the outlines stayed round and
	// crisp: dark marbles at the split and flat polka dots while fading (Neon look r4). Two fine octaves now fray
	// each outline into small torn bits, and the spill fades by eroding inward, not as a see-through disc.
	float ripple = 0.0;
	float amp = 0.62;
	vec2 rg = UV * vec2(34.0, 19.0) + vec2(born * 13.7, born * 5.3);
	for (int o = 0; o < 2; o++) {
		vec2 rc = floor(rg);
		vec2 rf = fract(rg);
		rf = rf * rf * (3.0 - 2.0 * rf);
		float h00 = fract(sin(dot(rc, vec2(12.9898, 78.233))) * 43758.5453);
		float h10 = fract(sin(dot(rc + vec2(1.0, 0.0), vec2(12.9898, 78.233))) * 43758.5453);
		float h01 = fract(sin(dot(rc + vec2(0.0, 1.0), vec2(12.9898, 78.233))) * 43758.5453);
		float h11 = fract(sin(dot(rc + vec2(1.0, 1.0), vec2(12.9898, 78.233))) * 43758.5453);
		ripple += amp * mix(mix(h00, h10, rf.x), mix(h01, h11, rf.x), rf.y);
		amp = 0.38;
		rg = rg * 2.37 + vec2(17.1, 3.9);
	}
	ALBEDO = pigment * mix(1.0, 0.62, thin) * mix(0.33, 1.0, body.r) * mix(1.0, 0.73, flight);
	// Issue 3019 run 2: dark wet umber droplets with a modest wet sheen. Run 1's olive ichor and hot highlights read as
	// glowing yellow-green orbs on the split seam (R506, Ryan Dec 3).
	SPECULAR = mix(0.20, 0.28, thin);
	ROUGHNESS = mix(0.22, 0.34, thin);
	float erode = smoothstep(0.40, 1.0, t);
	float cut = 0.14 + 0.34 * ripple + 0.55 * erode;
	float solid = smoothstep(cut, cut + 0.16, body.a);
	ALPHA = solid * mix(0.66, 0.92, 1.0 - thin) * mix(1.0, 0.80, flight) * (1.0 - 0.6 * erode);
#else
	float edge = 0.0;
	float wet = 0.0;
	float alpha = body.a;
	float tone = sqrt(dot(body.rgb, vec3(0.2126, 0.7152, 0.0722)));
#ifdef GASH
	// The tucked rim ends under the intact skin; outside it nothing of the wound is drawn.
	if (pocket_r > rim_out || COLOR.r < 0.48) { discard; }
	alpha = 1.0;
	edge = smoothstep(0.55, 0.97, pocket_r);
#elif defined(LIP)
	edge = mix(0.36, 0.92, clamp(length((UV - 0.5) * vec2(1.0, 1.35)) * 2.0, 0.0, 1.0));
#else
	edge = 1.0 - smoothstep(0.12, 0.78, depth);
#endif
	if (scene_t < born || alpha < 0.04) { discard; }
	float broad = sin(dot(UV, vec2(17.0, 11.0)) + patch_seed + 1.9 * sin(UV.y * 13.0 - patch_seed));
	float fibre = sin(dot(UV, vec2(31.0, 77.0)) + patch_seed + broad * 2.2);
	float grain = clamp(0.44 + broad * 0.20 + fibre * 0.12 + tone * 0.24, 0.0, 1.0);
	wet = smoothstep(0.38, 0.83, grain);
	ALBEDO = tissue_albedo(pigment, tissue_edge, edge, grain);
	ROUGHNESS = mix(ROUGHNESS + 0.15, 0.25, wet);
	SPECULAR = mix(0.19, specular_level, wet);
#ifdef GASH
	float depth = pocket_depth;
	// The baked lip atlas carries the wet fibre; the code waves only break it up, so no regular stripes.
	grain = clamp(0.30 + tone * 0.62 + broad * 0.06, 0.0, 1.0);
	wet = smoothstep(0.38, 0.83, grain);
	vec3 strata = tissue_structure(pocket_p * vec3(1.1, 1.1, 0.7) + vec3(patch_seed));
	float folds = mix(grain, strata.x, 0.40);
	// Issue 3019 run 6: a real wound, layered as the body is built (Ryan Dec 6: "the inside looks like an actual wound"):
	// the broken shell, a thin fibrous under-layer, red-brown muscle bundles down the wall, and a wet inner membrane on the
	// floor with veins that pulse and small sac pockets. The layer boundaries wander round the wound, never rings.
	vec2 u = pocket_p.xy;
	float ang = atan(u.y, u.x + 0.00001);
	float rw = pocket_r + 0.05 * sin(ang * 4.0 + patch_seed) + 0.035 * sin(ang * 9.0 - patch_seed * 1.3) + 0.04 * broad;
	float shell = smoothstep(0.80, 0.86, rw);
	float dermis = smoothstep(0.71, 0.77, rw) * (1.0 - shell);
	float muscle = smoothstep(0.36, 0.46, rw) * (1.0 - smoothstep(0.71, 0.77, rw));
	float pulse = 0.5 + 0.5 * sin(scene_t * 4.4 + patch_seed * 3.0);
	pulse *= pulse;
	// Inner membrane: dark wet tissue, raised veins that swell with the pulse, sac pockets with darker rims.
	float membrane = edge * (0.46 + 0.32 * strata.z);
	float pool = (1.0 - smoothstep(0.35, 0.85, pocket_r)) * strata.z * (1.0 - strata.x) * 0.55;
	float catchlight = smoothstep(0.31, 0.85, folds + membrane * 0.22);
	vec3 floor_tissue = tissue_albedo(pigment, tissue_edge, membrane * (1.0 - depth * 0.6), folds);
	float vein = strata.y * (1.0 - muscle * 0.7) * (1.0 - shell);
	floor_tissue = mix(floor_tissue, wound_muscle * mix(0.95, 1.30, pulse), vein * 0.85);
	float sac = sacs(u) * (1.0 - smoothstep(0.55, 0.75, pocket_r));
	float sac_rim = smoothstep(0.18, 0.34, sac) * (1.0 - smoothstep(0.40, 0.60, sac));
	floor_tissue = mix(floor_tissue, mix(pigment, pocket_ichor, 0.35) * mix(1.0, 1.25, pulse), smoothstep(0.45, 0.70, sac));
	floor_tissue *= 1.0 - 0.45 * sac_rim;
	floor_tissue = mix(floor_tissue * (1.0 - 0.10 * strata.y), pocket_ichor * 0.55, pool);
	// Muscle: bundles down the wall, each striated by fine fibres; the crests catch a wet sheen.
	float bundle = 0.5 + 0.5 * bundles(u);
	float fibres = 0.5 + 0.5 * sin(ang * fibre_count * 5.0 + 3.0 * sin(pocket_r * 9.0 + patch_seed) + broad * 1.5
		+ 2.5 * strata.x);
	fibres = mix(0.5, fibres, 0.55 + 0.45 * grain);
	vec3 muscle_col = wound_muscle * mix(0.50, 1.12, fibres) * mix(0.62, 1.05, bundle);
	// Under-layer: a thin dry fibrous band between the shell and the muscle (dull brown, never white).
	vec3 dermis_col = tissue_edge * mix(0.62, 0.95, fibres) * 0.85;
	AO = tissue_occlusion(depth, folds);
	AO_LIGHT_AFFECT = 0.65;
	// The torn wall and the tucked rim are the carapace's broken edge: laminated horn, layered through its depth.
	float lamina = 0.5 + 0.5 * sin(pocket_depth * 34.0 + broad * 1.3 + 2.0 * sin(atan(pocket_p.y, pocket_p.x) * 5.0 + patch_seed));
	float scute_grain = mix(0.55, 0.95, grain) * mix(0.80, 1.05, rim_tooth(pocket_p.xy)) * mix(0.62, 1.08, lamina);
	vec3 inner = mix(floor_tissue, muscle_col, muscle);
	inner = mix(inner, dermis_col, dermis);
	ALBEDO = mix(inner * mix(0.16, 0.85, AO) * mix(1.0, 0.62, depth), scute * scute_grain, shell);
	float damp = mix(1.0, 0.64, smoothstep(0.27, 1.0, t));
	float wet_floor = max(max(membrane * catchlight, pool), max(vein * 0.6, smoothstep(0.45, 0.8, sac))) * (1.0 - muscle) * damp;
	float wet_muscle = smoothstep(0.55, 0.95, bundle) * muscle * damp;
	ROUGHNESS = mix(mix(mix(0.70, 0.22, wet_floor), 0.36, wet_muscle), mix(0.50, 0.40, wet * damp), shell);
	ROUGHNESS = mix(ROUGHNESS, 0.82, dermis);
	SPECULAR = mix(mix(mix(0.10, 0.48, wet_floor), 0.34, wet_muscle), 0.24, shell);
	NORMAL_MAP_DEPTH = 0.35 * body.a;
	if (pocket_strand > 0.5) {
		// A torn sinew strand: long fibres along it, wet and a little lighter than the muscle it tore from.
		// Fibres run along the strand (round its ring), knotted a little along its length.
		float run = 0.5 + 0.5 * sin(UV.y * 6.2831853 * 3.0 + 1.6 * sin(strand_u * 17.0 + patch_seed));
		ALBEDO = mix(tissue_edge, wound_muscle, 0.6) * mix(0.42, 0.78, run);
		ROUGHNESS = mix(0.55, 0.36, run * damp);
		SPECULAR = 0.26;
		NORMAL_MAP_DEPTH = 0.0;
		AO = 1.0;
	}
#endif
#ifndef GASH
#ifdef LIP
	ALPHA = alpha;
#else
	ALPHA = alpha * (1.0 - smoothstep(0.48, 1.0, t));
#endif
#endif
#endif
	METALLIC = 0.0;
	EMISSION = vec3(0.0);
}
"""


static func enabled() -> bool:
	# The whole recipe replaces the legacy contact and death. A partial switch must leave that fallback in place.
	return SWITCH.on("core") and SWITCH.on("debris") and SWITCH.on("scorch")


const INTERIOR_FACTIONS := ["voidsworn", "hegemony", "corsair", "chorus", "ithar", "deathless"]
const RUPTURE_ROLES := ["tissue", "tissue_edge", "chitin", "ichor"]


static func interior_of(faction: String) -> Dictionary:
	return LOOK.of(faction).get("interior", {})


static func rgb(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))


static func role_rgb(profile: Dictionary, key: String) -> Vector3:
	var roles: Dictionary = profile.get("roles", {})
	return rgb(roles.get(key, roles.get(profile.get("skin", {}).get("role", "wall"), [0.055, 0.05, 0.045])))


static func light_rgb(profile: Dictionary) -> Vector3:
	return rgb(profile.get("cut", {}).get("light", [1.0, 0.5, 0.15]))


static func light_colour(profile: Dictionary) -> Color:
	var c := light_rgb(profile)
	return Color(c.x, c.y, c.z)


static func palette(profile: Dictionary) -> Dictionary:
	var roles: Dictionary = profile.get("roles", {})
	if not roles.has("tissue"):
		return {}
	var look := {}
	for key in RUPTURE_ROLES:
		var c := role_rgb(profile, key)
		look[key] = Color(c.x, c.y, c.z)
	# Issue 3019 run 6: the heavy wound's muscle layer is the kit's tendon role.
	if roles.has("tendon"):
		var m := role_rgb(profile, "tendon")
		look["tendon"] = Color(m.x, m.y, m.z)
	return look


static func section_roles(profile: Dictionary) -> Basis:
	return Basis(role_rgb(profile, "wall"), role_rgb(profile, "deck"), role_rgb(profile, "frame"))


static func section_cut(profile: Dictionary) -> Basis:
	return Basis(role_rgb(profile, "trim"), role_rgb(profile, "cut_edge"), role_rgb(profile, "scorched"))


static func bind_interior(mat: ShaderMaterial, profile: Dictionary) -> void:
	var cut: Dictionary = profile.get("cut", {})
	mat.set_shader_parameter("interior_roles", section_roles(profile))
	mat.set_shader_parameter("interior_cut", section_cut(profile))
	mat.set_shader_parameter("interior_hardware", Basis(
		role_rgb(profile, "machinery"), role_rgb(profile, "core"),
		role_rgb(profile, str(profile.get("skin", {}).get("role", "wall")))))
	mat.set_shader_parameter("interior_light_depth", float(cut.get("light_depth", 0.0)))
	mat.set_shader_parameter("interior_light", light_rgb(profile))
	var zones: Dictionary = profile.get("zone_tint", {})
	mat.set_shader_parameter("interior_prism", Basis(
		rgb(zones.get("gw_in_amber", [1.0, 1.0, 1.0])),
		rgb(zones.get("gw_in_green", [1.0, 1.0, 1.0])),
		rgb(zones.get("gw_in_violet", [1.0, 1.0, 1.0]))))
	mat.set_shader_parameter("interior_roughness", float(cut.get("roughness", 0.6)))
	mat.set_shader_parameter("interior_wall_max", float(profile.get("wall_max", 0.11)))


static func bind_tissue(mat: ShaderMaterial, look: Dictionary, prefix := "") -> void:
	for key in RUPTURE_ROLES:
		var c: Color = look.get(key, Color.BLACK)
		mat.set_shader_parameter(prefix + "rupture_" + key, Vector3(c.r, c.g, c.b))


static func _material(fx, asset: String, gash := false) -> ShaderMaterial:
	var defines := "#define LIP\n" if asset == "wound_lip" else ("#define ICHOR\n" if asset == "ichor_jet" else "")
	if gash:
		defines += "#define GASH\n"
	var code := SURFACE.replace("depth_prepass_alpha, ", "") if gash else SURFACE
	var m: ShaderMaterial = fx.mat(code, 0, defines, "Chorus heavy wound" if gash else "Chorus rupture")
	for slot in MAPS[asset]:
		var path := DIR + asset + "_" + str(FILES[slot]) + ".png"
		if ResourceLoader.exists(path, "Texture2D"):
			m.set_shader_parameter(slot, load(path))
	return m


# Tests inspect the material actually assigned to a draw, including the neutral data channels.
static func bound(m: ShaderMaterial, asset: String) -> bool:
	if m == null:
		return false
	if asset == "chitin_chip":
		return m.get_shader_parameter("chitin_map") is Texture2D and (m.get_shader_parameter("painted") != true
			or m.get_shader_parameter("hull_paint") is Texture2D)
	if not MAPS.has(asset):
		return false
	var colour := m.get_shader_parameter("atlas") as Texture2D
	if colour == null or colour.get_width() != colour.get_height() or colour.get_width() % 4 != 0:
		return false
	for slot in MAPS[asset]:
		var tex := m.get_shader_parameter(slot) as Texture2D
		var path := DIR + asset + "_" + str(FILES[slot]) + ".png"
		if tex == null or tex.get_size() != colour.get_size() or tex.resource_path != path:
			return false
	return true


static func warm_mats(fx, assets: Array) -> Array:
	var out := []
	for asset: String in assets:
		out.append(_material(fx, asset))
		if asset == "wound_lip":
			out.append(_material(fx, asset, true))
	return out


static func _chitin_mesh(fx, part := CHITIN_PART) -> Mesh:
	var meshes: Dictionary = fx.dstate.get_or_add("rupture_chitin_meshes", {})
	if meshes.has(part):
		return meshes[part]
	var scene := load(CHITIN_KIT) as PackedScene
	if scene == null:
		return null
	var state := scene.get_state()
	for i in state.get_node_count():
		if state.get_node_name(i) != part:
			continue
		for p in state.get_node_property_count(i):
			if state.get_node_property_name(i, p) == &"mesh":
				var mesh := state.get_node_property_value(i, p) as Mesh
				meshes[part] = mesh
				return mesh
	return null


static func chitin_material(fx, part := CHITIN_PART) -> ShaderMaterial:
	var mesh := _chitin_mesh(fx, part)
	var m: ShaderMaterial = fx.mat(CHITIN, 0, "", "Chorus chitin chip")
	if mesh != null and mesh.get_surface_count() > 0:
		var paint := mesh.surface_get_material(0) as StandardMaterial3D
		if paint != null:
			m.set_shader_parameter("chitin_map", paint.albedo_texture)
	return m


static func chitin(fx, colour: Color, p: Vector3, axis: Vector3, length: float, at: float,
		life: float, velocity: Vector3, wreck: Node3D = null, scute := "", paint := {}) -> MeshInstance3D:
	# Issue 3019 run 4: torn tissue chunks use the kit's broad body piece too (the thin spur was a sliver, unseen).
	var piece := SCUTE_PART if scute in ["scute_chip", "tissue", "tear"] else CHITIN_PART
	var m := chitin_material(fx, piece)
	if not paint.is_empty():
		var tint: Color = paint.tint
		m.set_shader_parameter("painted", true)
		m.set_shader_parameter("hull_paint", paint.maps[0])
		m.set_shader_parameter("paint_tint", Vector3(tint.r, tint.g, tint.b))
		m.set_shader_parameter("paint_uv", paint.uv)
		m.set_shader_parameter("paint_u", (paint.u as Vector2) * length)
		m.set_shader_parameter("paint_v", (paint.v as Vector2) * length)
	if not bound(m, "chitin_chip"):
		return null
	var mesh := _chitin_mesh(fx, piece)
	var bounds := mesh.get_aabb()
	m.set_shader_parameter("pigment", Vector3(colour.r, colour.g, colour.b))
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("center", bounds.get_center())
	m.set_shader_parameter("strut", wreck != null)
	if not scute.is_empty():
		# Both authored keratin pieces are thinnest in local X. Flatten before tumbling, not after it.
		# Run 4: each piece is broken along seeded planes and stretched unevenly, so no two read as the same oval.
		var seed_v := fposmod(p.dot(Vector3(1.73, 3.11, 2.37)) + at * 7.3, 97.0)
		var warp := Vector3(1.0, 0.8 + 0.4 * fposmod(seed_v * 0.618, 1.0), 0.8 + 0.4 * fposmod(seed_v * 0.382, 1.0))
		var shell := Vector3(0.24, 0.82, 1.12) if scute == "scute" else Vector3(0.31, 1.0, 0.84)
		if scute in ["tissue", "gristle", "tear"]:
			# Torn flesh is a thicker, lumpier chunk than a shell plate.
			shell = Vector3(0.62, 0.86, 1.0) if scute != "gristle" else Vector3(0.36, 0.55, 1.25)
		m.set_shader_parameter("piece_scale", shell * warp)
		m.set_shader_parameter("jag", 1.0)
		m.set_shader_parameter("piece_seed", seed_v)
		m.set_shader_parameter("half_size", bounds.size * 0.5)
	var part := "chitin_strut" if wreck != null else (scute if not scute.is_empty() else "chitin")
	var node := _spawn(fx, part, "chitin_chip", mesh, m,
		p, axis, Vector3.UP, at, life, velocity, wreck)
	var radius := bounds.size.length() * 0.5
	node.custom_aabb = AABB(-Vector3.ONE * radius, Vector3.ONE * (2.0 * radius))
	node.scale *= length / maxf(0.001, bounds.size.z if wreck != null else bounds.size.length())
	return node


static func draw(fx, part: String, asset: String, look: Dictionary, p: Vector3, axis: Vector3, up: Vector3,
		size: Vector2, at: float, life: float, velocity := Vector3.ZERO, parent: Node3D = null,
		frames := Vector2(0.0, 15.0), centered := false, seat := {}) -> MeshInstance3D:
	if not p.is_finite() or axis.length_squared() < 0.00001 or life <= 0.0:
		return null
	var gash := part == "heavy_wound"
	var m := _material(fx, asset, gash)
	if not bound(m, asset):
		return null
	var gristle := part == "gristle"
	var colour: Color = look.ichor if asset == "ichor_jet" else (look.chitin if gristle else look.tissue)
	m.set_shader_parameter("pigment", Vector3(colour.r, colour.g, colour.b))
	if asset != "ichor_jet":
		var rim: Color = look.chitin if gristle else look.tissue_edge
		m.set_shader_parameter("tissue_edge", Vector3(rim.r, rim.g, rim.b))
		m.set_shader_parameter("patch_seed", fposmod(p.dot(Vector3(1.73, 3.11, 2.37)), TAU))
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("first_frame", frames.x)
	m.set_shader_parameter("last_frame", frames.y)
	m.set_shader_parameter("surface_roughness", 0.37)
	var mesh := QuadMesh.new()
	mesh.size = size
	if gash:
		var scute: Color = look.chitin
		var fluid: Color = look.ichor
		m.set_shader_parameter("scute", Vector3(scute.r, scute.g, scute.b))
		m.set_shader_parameter("pocket_ichor", Vector3(fluid.r, fluid.g, fluid.b))
		m.set_shader_parameter("rupture_depth_plane", Vector4(0, 0, -1.0, 0.32))
		var mouth: Vector4 = seat.get("mouth", Vector4(minf(size.x, size.y) * MOUTH_SHARE, 0.0, 0.0, 0.0))
		m.set_shader_parameter("mouth_shape", mouth)
		# Issue 3019 run 6: the hit's own depth, lip curl, muscle bundles and sacs (scorch.gd wound_variant).
		var variant: Dictionary = seat.get("variant", {})
		var curl := float(variant.get("curl", 1.0))
		m.set_shader_parameter("bowl_depth", mouth.x * BOWL_DEPTH * float(variant.get("depth", 1.0)))
		m.set_shader_parameter("rim_height", mouth.x * RIM_HEIGHT * curl)
		m.set_shader_parameter("lip_curl", curl)
		m.set_shader_parameter("fibre_count", float(variant.get("fibres", 16)))
		m.set_shader_parameter("sac_count", float(variant.get("sacs", 3)))
		var muscle: Color = look.get("tendon", look.tissue.lerp(look.tissue_edge, 0.3) * Color(1.3, 0.8, 0.8))
		m.set_shader_parameter("wound_muscle", Vector3(muscle.r, muscle.g, muscle.b))
		m.set_shader_parameter("tuck_share", TUCK)
		m.set_shader_parameter("rim_out", RIM_OUT)
		# Fine enough for a smooth bowl wall and rim; the skin seat is one native ray per vertex.
		mesh.subdivide_width = 47
		mesh.subdivide_depth = 47
	# The moving bakes start at the left edge. The lip is centred on the wound contact.
	mesh.center_offset.x = 0.0 if centered else size.x * (0.44 if asset == "ichor_jet" else 0.40)
	if gash:
		seat["bowl_depth"] = float(m.get_shader_parameter("bowl_depth"))
	var surface: Mesh = _seat_pocket(mesh, seat) if gash else mesh
	var node := _spawn(fx, part, asset, surface, m, p, axis, up, at, life, velocity, parent)
	if asset != "wound_lip":
		node.extra_cull_margin += size.y * 0.5
	elif gash:
		node.extra_cull_margin += size.y * 0.30
	return node


# The hull's round mouth (fx_hull fx_mouth_edge shape 0): radius and three phases.
static func mouth_radius(mouth: Vector4, q: Vector2) -> float:
	var a := atan2(q.y, q.x) if q.length_squared() > 1e-10 else 0.0
	return mouth.x * (1.0 + 0.16 * sin(3.0 * a + mouth.y) + 0.09 * sin(5.0 * a + mouth.z) + 0.05 * sin(9.0 * a + mouth.w))


static func _seat_pocket(grid: QuadMesh, seat: Dictionary) -> ArrayMesh:
	# Fit to the strike-side plating, not an infinite tangent plane. A distant return or an
	# opposing face is not this scute. Unseated edges die out before they can hang over a gap.
	var arrays := grid.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var coverage := PackedColorArray()
	coverage.resize(verts.size())
	var reach := grid.size.x * 0.38
	var hull = seat.hull
	var frame: Transform3D = seat.frame
	var n := frame.basis.z
	var to_local := frame.basis.inverse()
	var mouth: Vector4 = seat.get("mouth", Vector4(minf(grid.size.x, grid.size.y) * MOUTH_SHARE, 0.0, 0.0, 0.0))
	var side := grid.subdivide_width + 2
	var rows := grid.subdivide_depth + 2
	var dense := side * rows == verts.size()
	# Issue 3019 run 2: hull rays on every second vertex, and only inside the wound's reach (about 260 on the 49 x 49
	# grid, fewer than the 289 of run 1). Run 1 lifted the bowl onto the skin where rib sides missed a ray or the skin dipped
	# between samples, which z-fought and broke the rim. Now a missed sample takes its lowest seated neighbour, and every
	# sample takes the lowest skin round it, so the bowl only ever sits below the skin it is cut through.
	var step := 2 if dense else 1
	var cols := (side - 2) / step + 2 if dense else verts.size()
	var lines := (rows - 2) / step + 2 if dense else 1
	var sample := func(sx: int, sy: int) -> int: return mini(sy * step, rows - 1) * side + mini(sx * step, side - 1)
	# Issue 3019 run 4: how far the skin inside the mouth falls away below the hit plane (a curved flank or a step).
	# The bowl seats under that skin, so the skin cut must reach down past it (scorch.gd _fit_pocket reads it).
	var drop := 0.0
	var hs := PackedFloat32Array()
	var ns := PackedVector3Array()
	var on := PackedByteArray()
	hs.resize(cols * lines)
	ns.resize(cols * lines)
	on.resize(cols * lines)
	for k in cols * lines:
		var i: int = sample.call(k % cols, k / cols) if dense else k
		ns[k] = Vector3.BACK
		var q := Vector2(verts[i].x, verts[i].y)
		if q.length() > (RIM_OUT + 0.3) * mouth_radius(mouth, q):
			continue
		var at := frame * verts[i]
		var hit: Dictionary = hull.ray(at + n * reach, -n)
		if hit.is_empty():
			continue
		var offset := n.dot((hit.p as Vector3) - at)
		if absf(offset) < reach and n.dot(hit.n) > 0.12:
			hs[k] = offset
			ns[k] = (to_local * (hit.n as Vector3)).normalized()
			on[k] = 1
			if q.length() <= 1.2 * mouth_radius(mouth, q):
				drop = maxf(drop, -offset)
	var near := func(k: int) -> Array:
		var out := []
		var cx := k % cols
		var cy := k / cols
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var x: int = cx + dx
				var y: int = cy + dy
				if x >= 0 and y >= 0 and x < cols and y < lines:
					out.append(y * cols + x)
		return out
	if dense:
		for _pass in 3:
			var filled := on.duplicate()
			for k in cols * lines:
				if on[k] == 1:
					continue
				var low := INF
				var nn := Vector3.ZERO
				for j: int in near.call(k):
					if on[j] == 1:
						low = minf(low, hs[j])
						nn += ns[j]
				if low < INF:
					hs[k] = low
					ns[k] = nn.normalized()
					filled[k] = 1
			on = filled
		var lowest := hs.duplicate()
		for k in cols * lines:
			for j: int in near.call(k):
				if on[j] == 1:
					lowest[k] = minf(lowest[k], hs[j])
		hs = lowest
	for i in verts.size():
		var hh := 0.0
		var nn := Vector3.ZERO
		var oo := 0.0
		if not dense:
			hh = hs[i]
			nn = ns[i]
			oo = float(on[i])
		else:
			var x := i % side
			var y := i / side
			var x0 := mini(x / step, cols - 1)
			var y0 := mini(y / step, lines - 1)
			var x1 := mini(x0 + 1, cols - 1)
			var y1 := mini(y0 + 1, lines - 1)
			var px0 := mini(x0 * step, side - 1)
			var py0 := mini(y0 * step, rows - 1)
			var fx_ := float(x - px0) / maxf(float(mini(x1 * step, side - 1) - px0), 1.0)
			var fy := float(y - py0) / maxf(float(mini(y1 * step, rows - 1) - py0), 1.0)
			var c := [y0 * cols + x0, y0 * cols + x1, y1 * cols + x0, y1 * cols + x1]
			var wts := [(1.0 - fx_) * (1.0 - fy), fx_ * (1.0 - fy), (1.0 - fx_) * fy, fx_ * fy]
			for k in 4:
				hh += hs[c[k]] * wts[k]
				nn += ns[c[k]] * wts[k]
				oo += float(on[c[k]]) * wts[k]
		verts[i].z = hh
		normals[i] = nn.normalized() if not nn.is_zero_approx() else Vector3.BACK
		var on_skin := oo >= 0.5 or verts[i].length_squared() < 1e-8
		coverage[i] = Color(1.0 if on_skin else 0.0, 0.0, 0.0)
	# Issue 3019: the hull's collision faces are flat. Blur their normals over the grid so the
	# wound shades smoothly instead of repeating the facets of the analysis mesh.
	if side * rows == verts.size():
		for _pass in 2:
			var soft := normals.duplicate()
			for i in verts.size():
				var x := i % side
				var y := i / side
				var sum := Vector3.ZERO
				for j in [i, i - 1 if x > 0 else i, i + 1 if x < side - 1 else i,
						i - side if y > 0 else i, i + side if i + side < verts.size() else i]:
					sum += normals[j]
				soft[i] = sum.normalized()
			normals = soft
	seat["skin_drop"] = drop
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = coverage
	var fitted := ArrayMesh.new()
	fitted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var strands := _strands(verts, side if dense else 0, mouth, float(seat.get("bowl_depth", mouth.x * BOWL_DEPTH)),
		seat.get("variant", {}).get("strands", []))
	if not strands.is_empty():
		fitted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, strands)
	return fitted


# Issue 3019 run 6: torn sinew strands across the opening, part of the wound's own mesh (one model, one material). Each
# spec is [angle, span, sag, thickness, snapped, phase]: an intact strand runs lip to lip and sags into the bowl; a snapped
# one hangs from one lip and curls down toward the floor. Both ends sit inside the torn wall, well under the skin.
static func _strands(verts: PackedVector3Array, side: int, mouth: Vector4, depth: float, specs: Array) -> Array:
	if specs.is_empty() or side < 3 or verts.size() < side * side:
		return []
	var x0 := verts[0].x
	var y0 := verts[0].y
	var dx := verts[1].x - x0
	var dy := verts[side].y - y0
	var rows := verts.size() / side
	var skin := func(q: Vector2) -> float:
		var ix := clampi(roundi((q.x - x0) / dx), 0, side - 1)
		var iy := clampi(roundi((q.y - y0) / dy), 0, rows - 1)
		return verts[iy * side + ix].z
	const SEG := 14
	const RING := 6
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var col := PackedColorArray()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for spec: Array in specs:
		var a := float(spec[0])
		var snapped := bool(spec[4])
		var r0 := mouth_radius(mouth, Vector2(cos(a), sin(a))) * 0.80
		var p0 := Vector2(cos(a), sin(a)) * r0
		var b := a + PI + float(spec[1])
		var p1 := Vector2(cos(b), sin(b)) * mouth_radius(mouth, Vector2(cos(b), sin(b))) * 0.80
		if snapped:
			# Hangs from its lip, inward and down, to a free torn end above the floor.
			p1 = p0.lerp(p1, 0.42) + Vector2(-sin(a), cos(a)) * mouth.x * 0.12 * signf(float(spec[1]))
		var z0: float = skin.call(p0) - depth * 0.30
		var z1: float = skin.call(p1) - depth * (0.62 if snapped else 0.30)
		var thick := mouth.x * float(spec[3])
		var base := pos.size()
		var pts := []
		for k in SEG + 1:
			var t := float(k) / SEG
			# A sinew is never a ruled line: it bows sideways a little as well as sagging.
			var q := p0.lerp(p1, t) + Vector2(-(p1 - p0).y, (p1 - p0).x).normalized() * mouth.x * 0.10 \
				* sin(PI * t) * sin(float(spec[5]) * TAU)
			var z := lerpf(z0, z1, t) - depth * float(spec[2]) * (4.0 * t * (1.0 - t) if not snapped else t * t * 0.5)
			pts.append(Vector3(q.x, q.y, z))
		for k in SEG + 1:
			var t := float(k) / SEG
			var along: Vector3 = ((pts[mini(k + 1, SEG)] as Vector3) - (pts[maxi(k - 1, 0)] as Vector3)).normalized()
			var ref := Vector3.BACK if absf(along.z) < 0.9 else Vector3.RIGHT
			var e1 := along.cross(ref).normalized()
			var e2 := along.cross(e1)
			# Thick at the roots, thin and frayed toward a torn end, a little uneven along its length.
			var w := thick * (0.75 + 0.25 * sin(t * 9.0 + float(spec[5]) * 6.0))
			w *= (1.0 - 0.75 * t) if snapped else (1.0 - 0.35 * sin(PI * t))
			var slack := (1.0 - absf(2.0 * t - 1.0)) if not snapped else t
			for j in RING:
				var ang := TAU * j / RING
				var off := e1 * cos(ang) + e2 * sin(ang)
				pos.append((pts[k] as Vector3) + off * w)
				nor.append(off)
				tangents.append_array([along.x, along.y, along.z, 1.0])
				col.append(Color(1.0, 1.0, slack, float(spec[5])))
				uv.append(Vector2(t, float(j) / RING))
		for k in SEG:
			for j in RING:
				var a0 := base + k * RING + j
				var a1 := base + k * RING + (j + 1) % RING
				idx.append_array([a0, a0 + RING, a1, a1, a0 + RING, a1 + RING])
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = pos
	out[Mesh.ARRAY_NORMAL] = nor
	out[Mesh.ARRAY_TANGENT] = tangents
	out[Mesh.ARRAY_COLOR] = col
	out[Mesh.ARRAY_TEX_UV] = uv
	out[Mesh.ARRAY_INDEX] = idx
	return out


static func _spawn(fx, part: String, asset: String, mesh: Mesh, m: ShaderMaterial, p: Vector3, axis: Vector3,
		up: Vector3, at: float, life: float, velocity: Vector3, parent: Node3D) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = "Rupture_" + part
	node.mesh = mesh
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = velocity.length() * life
	node.set_meta("rupture_part", part)
	node.set_meta("rupture_asset", asset)
	(parent if is_instance_valid(parent) else fx).add_child(node)
	place(node, p, axis, up)
	if part not in ["wreck_lip", "chitin_strut", "heavy_wound"]:
		fx.later(at + life, _expire.bind(weakref(node)))
	return node


static func _expire(ref: WeakRef) -> void:
	var node := ref.get_ref() as Node
	if is_instance_valid(node):
		node.queue_free()


static func place(node: Node3D, p: Vector3, axis: Vector3, up: Vector3) -> void:
	var x := axis.normalized()
	var y := up.slide(x)
	if y.length_squared() < 0.0001:
		y = (Vector3.UP if absf(x.y) < 0.9 else Vector3.RIGHT).slide(x)
	y = y.normalized()
	node.global_transform = Transform3D(Basis(x, y, x.cross(y)), p)


# The core's attached strands follow both torn faces until the atlas reaches its snap frame.
static func bridge(fx, node: MeshInstance3D, a: Node3D, a_local: Vector3, b: Node3D, b_local: Vector3) -> void:
	if node == null:
		return
	var links: Array = fx.dstate.get_or_add("rupture_links", [])
	links.append([weakref(node), weakref(a), a_local, weakref(b), b_local, (node.mesh as QuadMesh).size.x * 0.65])


static func follow_hull(fx, node: MeshInstance3D, pose: Callable) -> void:
	if node != null:
		var links: Array = fx.dstate.get_or_add("rupture_hull_links", [])
		links.append([weakref(node), pose, pose.call().affine_inverse() * node.global_transform])


static func queue_pocket(fx, target, contact: Vector3, size: float, fit: Callable) -> void:
	var pockets: Array = target.get_meta("rupture_pockets", [])
	var radius := size * 0.34
	# Pending fits take the same slots as visible wounds. A burst can evict a request without ever seating its grid.
	for i in range(pockets.size() - 1, -1, -1):
		var ref := pockets[i][0] as WeakRef
		var prior := ref.get_ref() as MeshInstance3D if ref != null else null
		if contact.distance_to(pockets[i][1]) < radius or (ref != null and (prior == null or prior.is_queued_for_deletion())):
			if prior != null: prior.queue_free()
			pockets.remove_at(i)
	if pockets.size() >= MAX_HULL_POCKETS:
		var oldest := (pockets.pop_front() as Array)[0] as WeakRef
		if oldest != null:
			var prior := oldest.get_ref() as MeshInstance3D
			if prior != null: prior.queue_free()
	pockets.append([null, contact, fit])
	target.set_meta("rupture_pockets", pockets)
	var queue: Dictionary = fx.dstate.get_or_add("rupture_pocket_queue", {})
	queue[target.get_instance_id()] = weakref(target)


# Issue 3019: each fitted heavy wound opens the hull's skin over its bowl, in the hull frame the breach
# shader uses (centre and radius, outward axis and cut depth, tangent, round shape with the wound's phases).
static func skin_mouths(target) -> Array:
	var out := []
	# Some checks hand the breach a plain Dictionary stand-in for a ship: it carries no pockets.
	if not target is Object:
		return out
	for pocket: Array in target.get_meta("rupture_pockets", []):
		var ref := pocket[0] as WeakRef
		var wound := ref.get_ref() as MeshInstance3D if ref != null else null
		if wound == null or wound.is_queued_for_deletion() or not wound.has_meta("skin_mouth"):
			continue
		out.append(wound.get_meta("skin_mouth"))
	return out


static func cut_skin(fx, target) -> void:
	if target.has_method("damage_surface"):
		load("res://fx/fx_breach.gd").refresh_skin(fx, target)


static func _fit_pockets(fx) -> void:
	var queue: Dictionary = fx.dstate.get("rupture_pocket_queue", {})
	for id in queue.keys():
		var target = (queue[id] as WeakRef).get_ref()
		if target == null:
			queue.erase(id)
			continue
		var pockets: Array = target.get_meta("rupture_pockets", [])
		for i in pockets.size():
			var pocket: Array = pockets[i]
			if pocket[0] != null:
				continue
			var wound := (pocket[2] as Callable).call(target) as MeshInstance3D
			if wound == null:
				pockets.remove_at(i)
			else:
				pockets[i] = [weakref(wound), pocket[1]]
			# The hull's own skin opens over the new bowl (and closes over any evicted one).
			cut_skin(fx, target)
			break   # one grid upload per hull per FX step, after the contact callbacks have applied the cap
		if pockets.is_empty() or pockets.back()[0] != null:
			queue.erase(id)
	if queue.is_empty():
		fx.dstate.erase("rupture_pocket_queue")


static func update(fx) -> void:
	if fx.dstate.has("rupture_pocket_queue"):
		_fit_pockets(fx)
	var links: Array = fx.dstate.get("rupture_links", [])
	for i in range(links.size() - 1, -1, -1):
		var link: Array = links[i]
		var card := (link[0] as WeakRef).get_ref() as MeshInstance3D
		var a := (link[1] as WeakRef).get_ref() as Node3D
		var b := (link[3] as WeakRef).get_ref() as Node3D
		if not is_instance_valid(card) or card.is_queued_for_deletion() or not is_instance_valid(a) or not is_instance_valid(b):
			if is_instance_valid(card): card.queue_free()
			links.remove_at(i)
			continue
		var p := a.to_global(link[2])
		var q := b.to_global(link[4])
		var delta := q - p
		if delta.length_squared() < 0.0001:
			continue
		place(card, (p + q) * 0.5, delta, Vector3.UP)
		var card_mesh := card.mesh as QuadMesh
		card_mesh.size.x = maxf(delta.length() * 1.18, float(link[5]))
	var hull_links: Array = fx.dstate.get("rupture_hull_links", [])
	for i in range(hull_links.size() - 1, -1, -1):
		var link: Array = hull_links[i]
		var card := (link[0] as WeakRef).get_ref() as MeshInstance3D
		if not is_instance_valid(card) or card.is_queued_for_deletion():
			hull_links.remove_at(i)
			continue
		var frame: Transform3D = link[1].call()
		if not frame.is_finite():
			card.queue_free()
			hull_links.remove_at(i)
		else:
			card.global_transform = frame * link[2]
