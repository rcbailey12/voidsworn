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
uniform vec4 interior_structure;
uniform vec3 interior_light;
uniform mat3 interior_prism;
uniform float interior_roughness = 0.6;
uniform float interior_wall_max = 0.11;
"""
const SECTION_DEPTH := """
instance uniform vec4 rupture_depth_plane : instance_index(15) = vec4(0.0);
"""
const SECTION := """
float section_line(float at, float width) {
	float aa = clamp(fwidth(at), 0.005, 0.35);
	return (1.0 - smoothstep(width, width + aa, abs(fract(at + 0.5) - 0.5)))
		* (1.0 - smoothstep(0.30, 0.66, aa));
}
float section_depth(vec4 plane, vec3 p, float fallback) {
	return dot(plane.xyz, plane.xyz) > 0.0 ? clamp(dot(plane, vec4(p, 1.0)), 0.0, 1.0) : fallback;
}
// Roles 0 wall, 1 deck, 2 frame, 3 cut edge. Light is returned as a mask, not baked into the pigment.
vec3 section_colour(vec3 p, float depth, int role, mat3 roles, mat3 cut, vec4 shape,
		float wall_max, out vec4 finish) {
	float warp = sin(p.z * 2.8 + p.x * 1.7) * shape.z;
	float deck = section_line(p.y * shape.x + warp, 0.12);
	float frame = section_line(p.z * shape.y + p.x * 0.48 + warp * 0.40, 0.10);
	float conduit = section_line(p.y * shape.x + warp + 0.29, 0.038) * (0.23 + 0.77 * frame);
	float band = sin(dot(p, vec3(1.7, 2.9, 3.4)) + depth * 5.3);
	float mottling = 0.5 + 0.5 * band * sin(dot(p, vec3(3.1, -2.1, 0.7)));
	float level = smoothstep(0.20, 0.82, depth);
	float edge = role == 3 ? 1.0 : 0.0;
	float recess = (1.0 - max(deck, frame)) * (1.0 - edge);
	float occlusion = mix(0.98, 0.40, depth) * mix(1.0, 0.52, recess);
	vec3 pigment = roles[min(role, 2)];
	pigment = mix(pigment, cut[0], max(deck * 0.38, frame * 0.55) * (0.36 + 0.64 * mottling));
	pigment = mix(pigment, cut[2], (1.0 - level) * (0.12 + 0.53 * mottling) * (1.0 - edge));
	pigment = mix(pigment, cut[1] * (0.61 + 0.39 * mottling), edge);
	pigment *= (0.72 + 0.40 * mottling) * mix(0.46, 1.0, occlusion);
	float mean_rgb = dot(pigment, vec3(0.333333));
	pigment *= mean_rgb > wall_max ? wall_max / mean_rgb : 1.0;
	float light_depth = mix(1.0, shape.w < 0.0 ? 1.0 - depth : depth, abs(shape.w));
	finish = vec4(occlusion, mottling, conduit * light_depth * (1.0 - edge), recess);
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
uniform sampler2D hull_paint : source_color, filter_linear_mipmap;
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

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
	float a = strut ? 0.0 : age * 5.7;
	mat3 spin = mat3(vec3(cos(a), 0.0, sin(a)), vec3(0.0, 1.0, 0.0), vec3(-sin(a), 0.0, cos(a)));
	vec3 p = VERTEX - center;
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
uniform float relief = 0.1;
uniform vec4 rupture_depth_plane;
uniform vec3 pocket_ichor;
varying vec3 pocket_p;
// Distance from the torn inner edge, the individual scute's crest, and distance from its outer edge.
vec3 contact_profile(vec2 uv) {
	vec2 q = (uv * 2.0 - 1.0) * vec2(1.0, 1.08);
	float r = length(q);
	float a = r > 0.0001 ? atan(q.y, q.x) : 0.0;
	float tooth = 1.0 - abs(fract(a * (6.0 / TAU) + patch_seed + 0.14 * sin(3.0 * a)) * 2.0 - 1.0);
	float mouth = 0.64 + 0.10 * sin(3.0 * a + patch_seed) + 0.045 * sin(11.0 * a - patch_seed);
	float bank = r - mouth + 0.11 * tooth;
	float silhouette = bank - mix(0.04, 0.23, tooth);
	return vec3(bank, tooth, silhouette);
}
""" + INTERIOR_TISSUE + """
#endif

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
#ifdef GASH
	vec3 profile = contact_profile(UV);
	float curl = smoothstep(-0.17, 0.013, profile.x) * (1.0 - smoothstep(0.018, 0.23, profile.x));
	// Keep the scute roots on the fitted skin. Lift the broken tips around the recessed floor.
	float tip = curl * (0.22 + 0.78 * profile.y * profile.y);
	VERTEX.z += tip * relief;
	// Depth below the mouth in local relief space, independent of the hull's curvature.
	pocket_p = vec3(UV - vec2(0.5), tip - 0.62 * (1.0 - smoothstep(-0.56, -0.04, profile.x)));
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
	ALBEDO = pigment * mix(vec3(1.0), vec3(1.38, 1.06, 0.58), thin)
		* mix(0.33, 1.14, body.r) * mix(1.0, 0.73, flight);
	SPECULAR = mix(0.27, 0.42, thin);
	ROUGHNESS = mix(0.22, 0.31, thin);
	ALPHA = body.a * mix(0.57, 0.9, 1.0 - thin) * mix(1.0, 0.83, flight)
		* (1.0 - smoothstep(0.40, 1.0, t));
#else
	float edge = 0.0;
	float wet = 0.0;
	float alpha = body.a;
	float tone = sqrt(dot(body.rgb, vec3(0.2126, 0.7152, 0.0722)));
#ifdef GASH
	vec3 profile = contact_profile(UV);
	float bank = profile.x;
	if (profile.z > 0.0 || COLOR.r < 0.48) { discard; }
	alpha = 1.0;
	edge = smoothstep(-0.40, -0.035, bank);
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
	vec3 slope = cross(dFdx(VERTEX), dFdy(VERTEX));
	if (dot(slope, slope) > 1e-12) {
		NORMAL = normalize(dot(slope, NORMAL) < 0.0 ? -slope : slope);
	}
	float depth = clamp(dot(rupture_depth_plane, vec4(pocket_p, 1.0)), 0.0, 1.0);
	vec3 strata = tissue_structure(pocket_p * vec3(1.6, 1.6, 0.7));
	float folds = mix(grain, strata.x, 0.62);
	float membrane = edge * (0.46 + 0.32 * strata.z);
	float pool = depth * strata.z * (1.0 - strata.x) * 0.28;
	float shell = smoothstep(-0.005, 0.018, bank + 0.024 * broad);
	float catchlight = smoothstep(0.31, 0.85, folds + membrane * 0.22);
	vec3 floor_tissue = tissue_albedo(pigment, tissue_edge, membrane * (1.0 - depth * 0.6), folds);
	floor_tissue = mix(floor_tissue * (1.0 - 0.38 * strata.y), pocket_ichor * 0.55, pool);
	AO = tissue_occlusion(depth, folds);
	AO_LIGHT_AFFECT = 0.65;
	float scute_grain = mix(0.69, 1.48, grain) * mix(0.68, 1.12, profile.y);
	ALBEDO = mix(floor_tissue * mix(0.22, 1.0, AO), scute * scute_grain, shell);
	float damp = mix(1.0, 0.64, smoothstep(0.27, 1.0, t));
	ROUGHNESS = mix(mix(0.73, 0.24, membrane * catchlight * damp), mix(0.47, 0.33, wet * damp), shell);
	SPECULAR = mix(mix(0.095, 0.52, membrane * catchlight * damp), 0.28, shell);
	NORMAL_MAP_DEPTH = 0.70 * body.a;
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
	return look


static func section_roles(profile: Dictionary) -> Basis:
	return Basis(role_rgb(profile, "wall"), role_rgb(profile, "deck"), role_rgb(profile, "frame"))


static func section_cut(profile: Dictionary) -> Basis:
	return Basis(role_rgb(profile, "trim"), role_rgb(profile, "cut_edge"), role_rgb(profile, "scorched"))


static func section_shape(profile: Dictionary) -> Vector4:
	var v: Array = profile.get("cut", {}).get("structure", [3.2, 3.7, 0.12, -0.70])
	return Vector4(v[0], v[1], v[2], v[3])


static func bind_interior(mat: ShaderMaterial, profile: Dictionary) -> void:
	mat.set_shader_parameter("interior_roles", section_roles(profile))
	mat.set_shader_parameter("interior_cut", section_cut(profile))
	mat.set_shader_parameter("interior_structure", section_shape(profile))
	mat.set_shader_parameter("interior_light", light_rgb(profile))
	var zones: Dictionary = profile.get("zone_tint", {})
	mat.set_shader_parameter("interior_prism", Basis(
		rgb(zones.get("gw_in_amber", [1.0, 1.0, 1.0])),
		rgb(zones.get("gw_in_green", [1.0, 1.0, 1.0])),
		rgb(zones.get("gw_in_violet", [1.0, 1.0, 1.0]))))
	mat.set_shader_parameter("interior_roughness", float(profile.get("cut", {}).get("roughness", 0.6)))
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
	var piece := SCUTE_PART if scute == "scute_chip" else CHITIN_PART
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
		m.set_shader_parameter("piece_scale", Vector3(0.24, 0.82, 1.12) if scute == "scute" else Vector3(0.31, 1.0, 0.84))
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
		m.set_shader_parameter("relief", size.y * 0.20)
		mesh.subdivide_width = 19
		mesh.subdivide_depth = 19
	# The moving bakes start at the left edge. The lip is centred on the wound contact.
	mesh.center_offset.x = 0.0 if centered else size.x * (0.44 if asset == "ichor_jet" else 0.40)
	var surface: Mesh = _seat_pocket(mesh, seat) if gash else mesh
	var node := _spawn(fx, part, asset, surface, m, p, axis, up, at, life, velocity, parent)
	if asset != "wound_lip":
		node.extra_cull_margin += size.y * 0.5
	elif gash:
		node.extra_cull_margin += size.y * 0.20
	return node


static func _seat_pocket(grid: QuadMesh, seat: Dictionary) -> ArrayMesh:
	# Fit to the strike-side plating, not an infinite tangent plane. A distant return or an
	# opposing face is not this scute. Unseated edges die out before they can hang over a gap.
	var arrays := grid.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var coverage := PackedColorArray()
	coverage.resize(verts.size())
	var reach := grid.size.x * 0.38
	var hull = seat.hull
	var frame: Transform3D = seat.frame
	var n := frame.basis.z
	for i in verts.size():
		var v := verts[i]
		var at := frame * v
		var hit: Dictionary = hull.ray(at + n * reach, -n)
		var height := 0.0
		var on_skin := v.length_squared() < 1e-8
		if not hit.is_empty():
			var offset := n.dot((hit.p as Vector3) - at)
			if absf(offset) < reach and n.dot(hit.n) > 0.12:
				height = offset
				on_skin = true
		verts[i].z = height
		coverage[i] = Color(1.0 if on_skin else 0.0, 0.0, 0.0)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = coverage
	var fitted := ArrayMesh.new()
	fitted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return fitted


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
