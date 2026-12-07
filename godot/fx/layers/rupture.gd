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
# Issue 3019 run 7: the bowl, the broken shell and the torn sinew are one mesh built on the hull (wound_mesh.gd).
const WOUND := preload("res://fx/layers/wound_mesh.gd")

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
// Issue 3019: the heavy wound is cut into the carapace, not a lump laid on it. Run 7: it is one mesh built on the hull
// (wound_mesh.gd): the stepped layers of the bowl, the broken shell with its thickness, pried shards and crack grooves,
// and the torn sinew. The hull's own skin shader cuts the same broken outline and cracks (fx_hull fx_armour).
// COLOR: r coverage (the tucked skirt only where the skin was found), g what the vertex is (0 bowl, 0.25 the shell's
// broken cross-section, 0.45 a shard's painted top, 1 sinew), b depth share (or the shell's lamina), a a seed.
uniform vec4 mouth_shape = vec4(1.0, 0.0, 0.0, 0.0);   // mouth radius in local units, then the hull's three phases
uniform float bowl_depth = 0.4;
uniform vec4 rupture_depth_plane;
uniform vec3 pocket_ichor;
// Issue 3019 run 6: each heavy wound is its own (Ryan Dec 6: "more variation or detail"). Seeded per hit in scorch.gd.
uniform float lip_curl = 1.0;
uniform vec3 wound_muscle;         // the fibrous muscle layer under the shell (the kit's tendon role)
// Run 7: a pried shard's top is the hull's own paint, taken from the plate the hit landed on (fx_fragments source).
uniform bool painted = false;
uniform sampler2D hull_paint : source_color, hint_default_white, filter_linear_mipmap;
uniform vec3 paint_tint = vec3(1.0);
uniform vec2 paint_uv;
uniform vec2 paint_u;
uniform vec2 paint_v;
// Run 9 (Neon look r8: flat untextured pebbles): a shard's top and the band under the skin cut also take the hull's own
// normal map from the same plate, so the carapace grain reads across them as it does on the hull.
uniform bool paint_bumped = false;
uniform sampler2D hull_normal : hint_normal, filter_linear_mipmap;
uniform float paint_bump = 1.0;
varying vec4 wound_layers;         // bowl: fibre, muscle, membrane weights and the bundle crest; sinew: slack, along
varying float pocket_depth;
varying float wound_kind;
// Run 8 (Neon look r7: two heavy wounds on B21_11's pod made a flat slab with slits): a younger wound that overlaps this
// one is one cavity with it. Its mouth (centre in this wound's mesh space, radius) clears this wound's shell and skirt.
uniform vec4 clip_mouths[2];
varying vec3 wound_local;
""" + INTERIOR_TISSUE + """
#endif

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
#ifdef GASH
	// Issue 3019 run 7: the mesh is built in place (wound_mesh.gd): nothing is pushed here but the sinew's slow sway.
	wound_layers = CUSTOM0;
	wound_kind = COLOR.g;
	pocket_depth = COLOR.b;
	wound_local = VERTEX;
	if (COLOR.g > 0.75) {
		VERTEX.z -= CUSTOM0.x * mouth_shape.x * 0.018 * (1.0 + sin(scene_t * 2.1 + COLOR.a * 6.2831853));
		// Run 8 (Neon look r7: B21_11's strands broke into dotted 1 px hairlines at cam 26): a strand is never thinner
		// than about 1.6 px on screen. The ring radius rides in CUSTOM0.z; the vertex moves out along its own normal.
		float dist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
		float per_px = 2.0 * dist / max(PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y, 1.0);
		float scale = max(length(MODEL_MATRIX[0].xyz), 1e-5);
		// Run 9 (Neon look r8: that floor made every strand a 3+ px bar): about a 1.4 px floor, and it never adds much.
		VERTEX += normalize(NORMAL) * clamp(0.7 * per_px / scale - CUSTOM0.z, 0.0, mouth_shape.x * 0.012);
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
	// The tucked skirt is drawn only where the skin was found over it; nothing of the wound lies on intact plating.
	if (COLOR.r < 0.48) { discard; }
	for (int k = 0; k < 2; k++) {
		// The shell and the tucked skirt give way inside a younger overlapping wound's mouth; its bowl carries on.
		if (clip_mouths[k].w > 0.0 && (wound_kind > 0.15 || pocket_depth < 0.2)
				&& length(wound_local.xy - clip_mouths[k].xy) < clip_mouths[k].w) { discard; }
	}
	alpha = 1.0;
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
	// Issue 3019 run 7: a real wound, as the body is built (Ryan Dec 6: "the inside looks like an actual wound"). The
	// layers are steps in the mesh; here each takes its own tissue: the shell's broken horn, a dull dry fibrous under-layer,
	// red-brown muscle whose bundle crests catch a wet sheen, and a wet inner membrane with darker veins and umber sacs.
	// The bake's wet fibre adds only fine grain. No white bone, no bright ichor; nothing is lighter than the hull's shadows.
	float depth = pocket_depth;
	float damp = mix(1.0, 0.64, smoothstep(0.27, 1.0, t));
	float g = clamp(0.32 + tone * 0.56 + broad * 0.05, 0.0, 1.0);
	float pulse = 0.5 + 0.5 * sin(scene_t * 4.4 + patch_seed * 3.0);
	pulse *= pulse;
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	vec3 col;
	float rough;
	float spec;
	float occl = 1.0;
	if (wound_kind > 0.75) {
		// Torn sinew: wet, darker as it hangs deeper, long fibres twisting round it.
		float run = 0.5 + 0.5 * sin(UV2.y * 6.2831853 * 3.0 + UV2.x * 23.0 + COLOR.a * 9.0);
		col = mix(wound_muscle, tissue_edge, 0.25) * mix(0.55, 0.92, run) * mix(1.0, 0.55, depth);
		rough = mix(0.36, 0.24, run * damp);
		spec = 0.42 * damp;
		occl = mix(1.0, 0.55, depth);
	} else if (wound_kind > 0.38) {
		// A pried shard's top: the hull's own paint, a little darker where it broke loose.
		// Run 8: the band under the skin cut (0.50) is the hull exactly, so the cut's pixel steps read as hull, not seam.
		float loose = wound_kind < 0.48 ? 0.82 : 1.0;
		vec2 puv = paint_uv + UV2.x * mouth_shape.x * paint_u + UV2.y * mouth_shape.x * paint_v;
		col = painted ? texture(hull_paint, puv).rgb * paint_tint * loose : scute * mix(0.75, 1.1, g) * loose;
		// Run 9: a loose shard darkens toward its broken rim (pocket_depth carries 0.3 there), so it reads as a broken
		// piece of the plate, not a pale tab laid on it.
		col *= wound_kind < 0.48 ? mix(1.0, 0.72, smoothstep(0.0, 0.3, pocket_depth)) : 1.0;
		rough = 0.58;
		spec = 0.30 * smoothstep(0.10, 0.40, ndv);
		if (painted && paint_bumped) {
			NORMAL_MAP = texture(hull_normal, puv).rgb;
		}
	} else if (wound_kind > 0.15) {
		// The shell's broken cross-section: laminated horn, its outer finish a thin dark line on top, the laminae in
		// bands through the plate's depth, wandering per broken plate.
		float lam = depth;
		float band = 0.5 + 0.5 * sin(lam * 17.0 + COLOR.a * 6.0 + 1.4 * sin(UV2.x * 21.0 + UV2.y * 15.0));
		// Run 8: the broken horn is no lighter than the shell itself (r7's 1.25 lifted the whole rim into a pale frame).
		vec3 horn = mix(scute * 0.95, mix(scute, tissue_edge, 0.40) * 0.80, band) * mix(0.8, 1.05, g);
		// Run 8 (Neon look r7): no darkened top band (it drew a second black outline against the skin cut); the
		// broken horn is darker only deep down, where it meets the tissue.
		col = horn * mix(1.0, 0.62, smoothstep(0.75, 1.0, lam));
		// A crack's groove is a chipped split: its bevelled walls take the light at the top and fall into shadow below,
		// so the geometry shades it, not black ink.
		col *= wound_kind > 0.28 && wound_kind < 0.33 ? mix(0.75, 0.30, lam) : 1.0;
		rough = 0.64;
		spec = 0.16 * smoothstep(0.08, 0.35, ndv);
	} else {
		float wsum = max(wound_layers.x + wound_layers.y + wound_layers.z, 0.0001);
		float wf = wound_layers.x / wsum;
		float wm = wound_layers.y / wsum;
		float wb = wound_layers.z / wsum;
		float crest = wound_layers.w;
		float vein = smoothstep(0.30, 0.62, UV2.x);
		float sac = UV2.y;
		// Run 8 (Neon look r7: "bright, smooth, salmon clay apron" and "a pasted-on glossy rosette"): the torn tissue is
		// darker and duller, more so the deeper it lies, the bundle troughs fall into shadow, and the wet comes on by
		// depth, not by layer, so the dry shelf runs into the wet floor with no hard disc edge.
		vec3 fibre_col = tissue_edge * mix(0.30, 0.46, g) * mix(0.85, 1.05, fibre * 0.5 + 0.5);
		vec3 muscle_col = wound_muscle * mix(0.34, 0.78, crest) * mix(0.82, 1.06, g);
		vec3 membrane_col = pigment * mix(0.70, 0.95, g);
		membrane_col = mix(membrane_col, wound_muscle * 0.45 * mix(0.9, 1.25, pulse), vein * 0.8);
		membrane_col = mix(membrane_col, mix(pigment, pocket_ichor, 0.55) * mix(0.9, 1.1, pulse) * (0.70 + 0.30 * sac),
			smoothstep(0.15, 0.6, sac));
		float wet_d = smoothstep(0.50, 0.97, depth);
		vec3 wall = (fibre_col * wf + muscle_col * (wm + wb)) / max(wf + wm + wb, 0.0001);
		col = mix(wall, membrane_col, wet_d * smoothstep(0.0, 0.5, wb + wet_d * 0.5));
		col *= mix(1.0, 0.42, depth);
		occl = mix(1.0, 0.38, depth) * mix(1.0, mix(0.55, 1.0, crest), wm);
		float wet_m = smoothstep(0.45, 0.95, crest);
		rough = mix(mix(0.86, mix(0.66, 0.44, wet_m), wm), mix(0.26, 0.16, max(vein, sac)), wet_d);
		spec = mix(mix(0.08, mix(0.12, 0.24, wet_m), wm), mix(0.38, 0.30, vein), wet_d);
		rough = mix(rough + 0.18, rough, damp);
		spec *= mix(0.7, 1.0, damp);
	}
	// Run 8: no brightness cap (Ryan's limits list removes them); the tissue colours above are dark on their own.
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec * smoothstep(0.03, 0.22, ndv);
	AO = occl;
	// Run 8: stronger cavity shadow and fibre relief (r7's 0.6 and 0.22 left the tissue smooth, Neon look r7).
	AO_LIGHT_AFFECT = 0.85;
	NORMAL_MAP_DEPTH = wound_kind < 0.15 ? 0.45 * body.a * (1.0 - 0.5 * smoothstep(0.5, 0.97, pocket_depth))
		: (wound_kind > 0.38 && wound_kind < 0.75 && painted && paint_bumped ? paint_bump : 0.0);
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
	# Issue 3212: the recipe no longer waits on the scorch switch. Scorch stays out of the default and of "all" (PR 3051,
	# Neon blocker on issue 3146) because of its broad shader patches; the rupture's own wound lips and pockets ride on
	# this recipe instead, through wound_parts().
	return SWITCH.on("core") and SWITCH.on("debris")


# Issue 3212: the Chorus wound lip and pocket (fx/layers/scorch.gd rupture_lip, rupture_pocket, warm_mats) whenever the
# rupture recipe runs, with or without the scorch layer's broad hull, slag and wound shader patches. Null when the
# recipe is off. load(), not preload: scorch.gd preloads this file.
static func wound_parts():
	return load("res://fx/layers/scorch.gd") if enabled() else null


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
		# Issue 3019 run 6: the hit's own depth and lip curl (scorch.gd wound_variant); run 7 builds the rest into the mesh.
		var variant: Dictionary = seat.get("variant", {})
		var curl := float(variant.get("curl", 1.0))
		m.set_shader_parameter("bowl_depth", mouth.x * BOWL_DEPTH * float(variant.get("depth", 1.0)))
		m.set_shader_parameter("lip_curl", curl)
		var muscle: Color = look.get("tendon", look.tissue.lerp(look.tissue_edge, 0.3) * Color(1.3, 0.8, 0.8))
		m.set_shader_parameter("wound_muscle", Vector3(muscle.r, muscle.g, muscle.b))
		# Run 7: the pried shards wear the hull's own paint from the plate the hit landed on.
		var paint: Dictionary = seat.get("paint", {})
		var maps: Array = paint.get("maps", [])
		if not maps.is_empty() and maps[0] is Texture2D:
			var tint: Color = paint.get("tint", Color.WHITE)
			m.set_shader_parameter("painted", true)
			m.set_shader_parameter("hull_paint", maps[0])
			m.set_shader_parameter("paint_tint", Vector3(tint.r, tint.g, tint.b))
			m.set_shader_parameter("paint_uv", paint.get("uv", Vector2.ZERO))
			m.set_shader_parameter("paint_u", paint.get("u", Vector2.ZERO))
			m.set_shader_parameter("paint_v", paint.get("v", Vector2.ZERO))
			if maps.size() > 2 and maps[2] is Texture2D:
				m.set_shader_parameter("paint_bumped", true)
				m.set_shader_parameter("hull_normal", maps[2])
				m.set_shader_parameter("paint_bump", maxf(float(paint.get("normal_scale", 1.0)), 0.5))
	# The moving bakes start at the left edge. The lip is centred on the wound contact.
	mesh.center_offset.x = 0.0 if centered else size.x * (0.44 if asset == "ichor_jet" else 0.40)
	if gash:
		seat["bowl_depth"] = float(m.get_shader_parameter("bowl_depth"))
	var surface: Mesh = WOUND.build(seat, size.x) if gash else mesh
	var node := _spawn(fx, part, asset, surface, m, p, axis, up, at, life, velocity, parent)
	if asset != "wound_lip":
		node.extra_cull_margin += size.y * 0.5
	elif gash:
		node.extra_cull_margin += size.y * 0.30
		node.set_meta("wound_side", size.x)
	return node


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
