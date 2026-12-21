extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
# Issue 2419 / Issue 3303 (RULEBOOK 6.9a, R492): the CORE layer (the fireball or hot core glow after the flash).
#
# Every hit and death core draws an authored Blender 4x4 flipbook (CORE_FLIPBOOK below, sampling baked atlas,
# optical-flow motion and thickness maps) on the shared picture pool (fx.picture). No procedural noise ball or
# Voronoi orb remains. Faction colours come solely from damage_glow in faction_looks.json (R546), graded on the
# baked heat and coverage. Glasswrights use the authored lw_core_glasswright_death bake (no flame); Eclipse uses
# the authored core_eclipse collapsing void-core bake (no flame); Hullbreakers use core_hullbreaker; wing deaths
# use core_wing; station falls use core_station; Sunward and default hits use lw_core_sunward_heavy_hit; Meridian
# deaths use the on-disk death/{small,cruiser,capital}/flash_* flipbook until PR 3204 lands its Option B atlases.
# The Chorus and acid melts get nothing. Its own random seed (a hash of the point), so it never moves fx.rng.
# Reduce flashing: lower peak, slower rise (live through fx_calm, and at spawn).

const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://fx/faction_look.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")

const FLAME := 0.0
const GLASS := 1.0
const GUTTER := 2.0

const DEATH_LIFE := 0.66        # flame cap 0.70
const HEAT_HOLD := 0.20         # full heat cap 0.25
# The 140 px reference is the existing heavy torpedo staging read.
const HEAVY_HIT_PX := 140.0
const DEATH_SCALE := {"wing": 0.22, "small": 0.78, "destroyer": 1.05, "cruiser": 1.95, "capital": 2.8}
# Issue 3064 run 2 (Neon look r1, cohesion fix (a)): a death core card is at most this share of the dying hull's length
# (times the beat for a follow-on pop).
const DEATH_BODY_MAX_L := 0.5

# Authored Blender 4x4 flipbooks used by the shared core layer.
# Each entry: prefix (relative to res://fx/atlases/, without _<channel>.png), cell crop rect, active [first, last] cells,
# and grade Vector2(heat_scale, alpha_scale) normalizing optical-depth heat and coverage across bake families.
const CORE_ATLASES := {
	"sunward_hit": {
		"prefix": "layer_pilots/lw_core_sunward_heavy_hit/lw_core_sunward_heavy_hit",
		"rect": Vector4(0.38, 0.38, 0.35, 0.35),
		"frames": Vector2(1.0, 5.0),
		"grade": Vector2(2.2, 1.50),
	},
	"glasswright": {
		"prefix": "layer_pilots/lw_core_glasswright_death/lw_core_glasswright_death",
		"rect": Vector4(0.36, 0.34, 0.31, 0.31),
		"frames": Vector2(1.0, 4.0),
		"grade": Vector2(2.1, 1.45),
	},
	"core_hullbreaker": {
		"prefix": "cores/core_hullbreaker/core_hullbreaker",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.0, 1.0),
	},
	"core_eclipse": {
		"prefix": "cores/core_eclipse/core_eclipse",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.0, 1.0),
	},
	"core_wing": {
		"prefix": "cores/core_wing/core_wing",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.15, 1.0),
	},
	"core_station": {
		"prefix": "cores/core_station/core_station",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(0.92, 0.95),
	},
	# Meridian uses volumetric billowing cells 6..14 of death/*/cool (never the circular ring in flash cells 0..3)
	# until PR 3204 lands its Option B Meridian atlases.
	"meridian_small": {
		"prefix": "death/small/cool",
		"rect": Vector4(0.37, 0.37, 0.26, 0.26),
		"frames": Vector2(6.0, 14.0),
		"grade": Vector2(2.6, 1.50),
	},
	"meridian_cruiser": {
		"prefix": "death/cruiser/cool",
		"rect": Vector4(0.37, 0.37, 0.26, 0.26),
		"frames": Vector2(6.0, 14.0),
		"grade": Vector2(2.6, 1.50),
	},
	"meridian_capital": {
		"prefix": "death/capital/cool",
		"rect": Vector4(0.37, 0.37, 0.26, 0.26),
		"frames": Vector2(6.0, 14.0),
		"grade": Vector2(2.6, 1.50),
	},
}

const CORE_FLIPBOOK := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
""" + SH.COMMON + PILOT.METAL_FIRE_GRADE + SH.SMOKE_LIGHT + """
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D motion : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
uniform sampler2D normal_map : hint_normal, filter_linear, repeat_disable;
uniform bool use_normal_map = false;
uniform bool baked_palette = false;
uniform float organic_mode = 0.0;
uniform float flow_range_uv = 0.125;
uniform bool oriented_axis = false;
uniform vec3 card_axis = vec3(1.0, 0.0, 0.0);
#ifndef COMPAT
uniform sampler2D core_depth : hint_depth_texture, filter_nearest;
#endif
uniform float born = 0.0;
uniform float lifetime = 0.66;
uniform float heat_hold = 0.20;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float max_extent = 0.0;   // issue 3064 run 3: a death core's hull cap, which the pixel floor cannot pass (0: none)
uniform float floor_after_cap = 0.0;   // issue 3887 R3: a wreck secondary's screen floor (px), held after the hull cap (0: none)
uniform float intensity = 3.8;
uniform float afterglow = 1.0;    // issue 3887: wreck cooling; also scales the baked palette's minimum gain (reset each take)
uniform float punch = 1.0;        // extra peak and size while at full heat (heavy hits)
uniform float calm_intensity = 1.0;
uniform float soft_flash = 0.0;
uniform bool impact_star = false;
uniform bool impact_tight = false;
uniform float mode = 0.0;
uniform bool metal_fire = false;
uniform float seed = 0.0;
uniform float soot = 0.0;
uniform vec3 velocity = vec3(0.0);
uniform vec3 push_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 hot_col = vec3(0.0);
uniform vec3 mid_col = vec3(0.0);
uniform vec3 ember_col = vec3(0.0);
uniform vec4 atlas_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec2 frame_range = vec2(0.0, 15.0);
uniform vec2 atlas_grade = vec2(1.0, 1.0);
varying float elapsed;
varying float particle_depth;
varying vec2 card_right;
varying vec2 card_up;

vec2 cell_uv(vec2 uv, float frame) {
	return (vec2(mod(frame, 4.0), floor(frame / 4.0)) + clamp(uv, vec2(0.001), vec2(0.999))) / 4.0;
}

vec3 ramp(float h, float calm) {
	vec3 c = mix(ember_col * 0.22, ember_col * 0.85, smoothstep(0.0, 0.28, h));
	c = mix(c, mid_col, smoothstep(0.24, 0.62, h));
	c = mix(c, hot_col, smoothstep(0.58, 0.88, h));
	c = mix(c, vec3(1.0, 0.96, 0.88), smoothstep(0.86, 1.05, h) * (1.0 - 0.55 * calm));
	return c;
}

// AgX-safe fiery flame curve (mirrors pilot.gd fire_flame): pulls green and blue down so broad lobes stay vivid
// red-orange and amber under AgX instead of clipping to matte cream, while rolling red softly past knee toward cap.
vec3 flame_grade(vec3 base_col, float cap) {
	float m = max(base_col.r, 0.0001);
	vec3 v = m * vec3(1.0, pow(clamp(base_col.g / m, 0.0, 1.0), 2.4), pow(clamp(base_col.b / m, 0.0, 1.0), 3.4));
	float knee = min(0.78, cap);
	float r = m <= knee ? m : knee + (cap - knee) * tanh((m - knee) / max(cap - knee, 0.0001));
	return v * (r / m);
}

void vertex() {
	elapsed = scene_t - born;
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * max(elapsed, 0.0);
	vec3 smoke_wp = centre;
	smoke_sun = normalize((VIEW_MATRIX * vec4(smoke_sun_dir, 0.0)).xyz);
	for (int i = 0; i < 4; i++) {
		smoke_lights[i] = smoke_card_light(smoke_wp, smoke_lpos[i], VIEW_MATRIX);
	}
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	// Keep slight depth clearance on the struck plate without hiding behind the hull.
	view_c.z += min(extent * 0.04, 0.30);
	particle_depth = -view_c.z;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	if (max_extent > 0.0) { size = min(size, max_extent); }
	if (floor_after_cap > 0.0) { size = max(size, px_world(floor_after_cap, -view_c.z, PROJECTION_MATRIX)); }
	if (oriented_axis) {
		vec2 dir2 = (VIEW_MATRIX * vec4(card_axis, 0.0)).xy;
		float dl = length(dir2);
		card_right = dl > 0.0001 ? dir2 / dl : vec2(1.0, 0.0);
	} else {
		float sp = seed * 6.2831853;
		card_right = vec2(cos(sp), sin(sp));
	}
	card_up = vec2(-card_right.y, card_right.x);
	vec2 local = card_right * VERTEX.x + card_up * VERTEX.y;
	POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(local * size, 0.0), 1.0);
}

void fragment() {
	float t = elapsed;
	float age = t / max(lifetime, 0.001);
	if (age < 0.0 || age >= 1.0) { discard; }
	float calm = max(soft_flash, step(0.001, calm_intensity) * fx_calm);
	float power = mix(intensity, min(intensity, calm_intensity), calm) / 3.8;
	float pk = mix(punch, 1.0, calm);

	// Advance smoothly across the authored bake's active cells.
	float play_age = mix(age, max(0.0, (age - 0.35) / 0.65), calm * 0.45);
	float frame = mix(frame_range.x, frame_range.y, clamp(play_age, 0.0, 1.0));
	float a = floor(frame);
	float b = min(a + 1.0, frame_range.y);
	float blend = fract(frame);
	vec2 uv = atlas_rect.xy + UV * atlas_rect.zw;
	float flow_k = flow_range_uv * 2.0;
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * flow_k;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * flow_k;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	// Issue 3303 run 2: drive heat from volumetric optical depth (thick.r) and density-weighted heat (thick.b * gas.a),
	// never unpremultiplied RGB luminance (which stays ~1.0 out to the straight-alpha fringe and bleached cores flat).
	float dense_heat = clamp(thick.b * gas.a * atlas_grade.x, 0.0, 1.0);
	float baked_heat = clamp((thick.r * 0.72 + thick.b * gas.a * 0.28) * atlas_grade.x, 0.0, 1.0);

	// Volumetric relief from baked optical thickness gradient.
	vec2 e = vec2(1.0 / float(textureSize(thickness, 0).x), 0.0);
	float dx = texture(thickness, ua + e.xy).r - texture(thickness, ua - e.xy).r;
	float dy = texture(thickness, ua + e.yx).r - texture(thickness, ua - e.yx).r;
	vec3 normal = normalize(vec3((card_up * dy - card_right * dx) * 18.0, 0.55));
	vec3 sun = smoke_sun;   // issue 4205: the battle sun (SH.SMOKE_LIGHT)
	float lit = 0.50 + 0.50 * max(dot(normal, sun), 0.0);

	// Full heat capped at heat_hold (<= 0.25 s), then fast cooling and snuff-out (<= 0.70 s).
	float H = t < heat_hold ? 1.0 : exp(-(t - heat_hold) / max((lifetime - heat_hold) * 0.42, 0.01));
	float fade = 1.0 - smoothstep(0.68, 1.0, age);
	float soft_env = mix(1.0, sin(age * 3.14159265), calm);
	float cov = pow(clamp(gas.a * atlas_grade.y, 0.0, 1.0), 1.35);
	float depth_soft = 1.0;
#ifndef COMPAT
	float z = texture(core_depth, SCREEN_UV).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	depth_soft = clamp((-hit.z / hit.w - particle_depth) / max(extent * 0.02, 0.04), 0.0, 1.0);
#endif

	vec3 col = vec3(0.0);
	float alpha = 0.0;
	if (baked_palette) {
		float n_lit = mix(0.90, 1.12, lit);
		vec3 n_smoke = normal;
		if (use_normal_map) {
			vec3 nm = mix(texture(normal_map, ua).rgb, texture(normal_map, ub).rgb, blend) * 2.0 - 1.0;
			nm.xy = card_right * nm.x + card_up * nm.y;
			float nlen = length(nm);
			vec3 n_surf = nlen > 0.05 ? nm / nlen : vec3(0.0, 0.0, 1.0);
			n_lit = 0.76 + 0.34 * max(dot(n_surf, sun), 0.0);
			n_smoke = n_surf;
		}
		// Issue 4205: only the cool smoke and soot take the sun, the ambient and the live combat lights; the baked heat
		// keeps its own faction colour and brightness.
		vec3 smoke_rgb = mix(smoke_light(n_smoke, 1.0 - thick.r), vec3(1.0), smoothstep(0.30, 0.75, baked_heat));
		float fade_in = smoothstep(0.0, 0.03, age);
		if (organic_mode > 0.5) {
			col = gas.rgb * n_lit * smoke_rgb * mix(1.0, 0.88, calm) * fx_gain;
			alpha = clamp(gas.a * atlas_grade.y, 0.0, 1.0) * fade_in * fade * depth_soft * soft_env;
		} else {
			float luma = dot(gas.rgb, vec3(0.2126, 0.7152, 0.0722));
			float calm_k = mix(1.0, 0.64, calm);
			float gain = mix(0.92, 1.34, smoothstep(0.14, 0.82, luma)) * clamp(power, 0.45, 1.45) * calm_k * fx_gain;
			vec3 raw = gas.rgb * n_lit * smoke_rgb * gain;
			float knee = mix(1.35, 0.82, calm);
			vec3 soft_hi = raw / (vec3(1.0) + raw * mix(0.22, 0.46, calm));
			col = mix(raw, soft_hi * knee, smoothstep(0.55, 1.45, luma * gain));
			alpha = clamp(gas.a * atlas_grade.y, 0.0, 1.0) * fade_in * fade * depth_soft * soft_env;
		}
	} else if (mode < 0.5) {
		// FLAME: volumetric orange-amber fire under AgX, red-orange outer ember, tight hot gold heart only at peak depth.
		float heat = clamp(pow(baked_heat, 0.85) * H * mix(0.72, 1.16, lit), 0.0, 1.0);
		float pk_t = t < heat_hold ? pk : mix(pk, 1.0, smoothstep(heat_hold, heat_hold + 0.14, t));
		float body_gain = (0.55 + 1.25 * heat) * power * pk_t;
		float body_cap = mix(1.08, 0.56, calm);
		vec3 raw_body = metal_fire ? metal_fire_color(0.18 + 0.66 * heat, body_gain) : ramp(0.18 + 0.66 * heat, calm) * body_gain * fx_gain;
		vec3 body = flame_grade(raw_body, body_cap);
		float heart_m = smoothstep(0.84, 0.99, baked_heat * H) * (1.0 - smoothstep(heat_hold * 0.85, heat_hold * 1.9, t)) * (1.0 - calm);
		vec3 raw_heart = metal_fire ? metal_fire_color(0.94, 1.85 * power * pk_t) : ramp(0.94, calm) * 1.85 * power * pk_t * fx_gain;
		vec3 heart = flame_grade(raw_heart, 2.25);
		col = mix(body, heart, heart_m * 0.68);
		alpha = cov * smoothstep(0.01, 0.18, dense_heat) * mix(0.26, 0.88, smoothstep(0.04, 0.65, heat)) * fade * depth_soft * soft_env;
	} else if (mode < 1.5) {
		// GLASS: authored lw_core_glasswright_death stored light with drawn-cane opalescent prism dispersion.
		vec2 c = UV - 0.5;
		float ang = atan(c.y, c.x);
		float rad = length(c);
		vec3 bow = 0.50 + 0.50 * cos(ang * 2.0 + rad * 7.5 + vec3(0.2, 2.3, 4.4));
		float g_heat = clamp(thick.b * atlas_grade.x * mix(0.55, 1.0, H) * mix(0.78, 1.12, lit), 0.0, 1.0);
		float fringe = smoothstep(0.05, 0.42, g_heat) * (1.0 - smoothstep(0.58, 0.95, g_heat));
		vec3 cyan_glass = vec3(0.42, 0.82, 1.08);
		vec3 opal_core = vec3(0.88, 0.96, 1.12);
		vec3 gcol = mix(cyan_glass * (0.65 + 0.85 * g_heat), opal_core * 1.35, smoothstep(0.42, 0.88, g_heat)) + bow * fringe * 0.85;
		col = gcol * power * fx_gain;
		alpha = pow(clamp(gas.a * atlas_grade.y, 0.0, 1.0), 1.15) * smoothstep(0.01, 0.10, g_heat) * fade * depth_soft * soft_env * 0.92;
	} else {
		// GUTTER (Eclipse void collapse / Meridian cool plasma): vivid faction gradient with soft alpha, no white-out.
		float flick_v = mix(1.0, 0.84 + 0.16 * sin(t * 42.0 + seed * 19.0), 1.0 - calm);
		float heat = clamp((thick.r * 0.65 + thick.b * gas.a * 0.35) * atlas_grade.x * mix(0.50, 1.0, H) * mix(0.76, 1.12, lit), 0.0, 1.0);
		vec3 norm_mid = mid_col / max(max(mid_col.r, max(mid_col.g, mid_col.b)), 0.001);
		vec3 deep = pow(clamp(norm_mid, 0.0, 1.0), vec3(3.0));
		vec3 vivid = pow(clamp(norm_mid, 0.0, 1.0), vec3(1.8));
		vec3 base = deep * (0.38 + 0.82 * smoothstep(0.03, 0.48, heat));
		vec3 tinted = mix(base, vivid * 1.18, smoothstep(0.38, 0.82, heat));
		float heart_m = smoothstep(0.82, 0.99, baked_heat) * smoothstep(0.68, 0.96, thick.r) * H * (1.0 - 0.55 * calm);
		tinted = mix(tinted, mix(vivid, hot_col, 0.35) * 1.35, heart_m * 0.60);
		col = tinted * flick_v * power * fx_gain;
		alpha = cov * smoothstep(0.01, 0.16, dense_heat) * mix(0.34, 0.86, smoothstep(0.04, 0.72, heat)) * fade * depth_soft * soft_env;
	}
	if (impact_star) {
		alpha *= mix(0.28, 0.24, smoothstep(0.0, 1.0 / 60.0, t));
		col *= min(1.0, 1.0 / max(dot(col, vec3(0.2126, 0.7152, 0.0722)), 0.001));
	} else if (impact_tight) {
		alpha *= mix(0.66, 0.22, smoothstep(0.0, 1.0 / 60.0, t));
		col = min(col, vec3(1.0));
	}
	ALBEDO = col * afterglow;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""


static func is_core_mat(m: Material) -> bool:
	return m is ShaderMaterial and (m as ShaderMaterial).shader != null \
		and (m as ShaderMaterial).shader.code.ends_with(CORE_FLIPBOOK)


static func _mode(faction: String, death: bool) -> float:
	match LOOK.of(faction).get("death", {}).get("style", ""):
		"shatter": return GLASS
		"peel": return GUTTER
		"arc": return GUTTER if death else FLAME
	return FLAME


static func _atlas_kind(faction: String, mode: float, death: bool, tier: String, station := false) -> String:
	if station or death:
		return DEATH_VFX.asset_for_faction(faction, station, "core")
	if mode == GLASS:
		return "glasswright"
	if faction == "eclipse":
		return "core_eclipse"
	if faction == "hullbreakers":
		return "core_hullbreaker"
	return "sunward_hit"


static func _tex_path(kind: String, channel: String) -> String:
	if DEATH_VFX.has_asset(kind):
		return DEATH_VFX.tex_path(kind, channel)
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	return "res://fx/atlases/" + str(row["prefix"]) + "_" + channel + ".png"


static func _kind_bucket(kind: String) -> String:
	match kind:
		"glasswright":
			return "glasswrights"
		"core_hullbreaker":
			return "hullbreakers"
		"core_eclipse":
			return "eclipse"
		"meridian_small", "meridian_cruiser", "meridian_capital":
			return "meridian"
	return ATLAS_STOCK.COMMON_BUCKET


static func _load_tex(fx, path: String, bucket := ATLAS_STOCK.COMMON_BUCKET) -> Texture2D:
	if fx != null and "dstate" in fx:
		var cache: Dictionary = fx.dstate.get("core_atlases", {})
		if cache.has(path) and cache[path] is Texture2D:
			return cache[path] as Texture2D
		var tex := ATLAS_STOCK.fetch(path, bucket)
		cache[path] = tex
		fx.dstate["core_atlases"] = cache
		return tex
	return ATLAS_STOCK.fetch(path, bucket)


static func _bind_atlas(fx, m: ShaderMaterial, kind: String) -> void:
	if DEATH_VFX.has_asset(kind):
		DEATH_VFX.bind_asset(fx, m, kind)
		m.set_meta("core_bound_kind", kind)
		return
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	var bucket := _kind_bucket(kind)
	m.set_shader_parameter("atlas", _load_tex(fx, _tex_path(kind, "color"), bucket))
	m.set_shader_parameter("motion", _load_tex(fx, _tex_path(kind, "flow"), bucket))
	m.set_shader_parameter("thickness", _load_tex(fx, _tex_path(kind, "thickness"), bucket))
	m.set_shader_parameter("use_normal_map", false)
	m.set_shader_parameter("baked_palette", false)
	m.set_shader_parameter("organic_mode", 0.0)
	m.set_shader_parameter("flow_range_uv", 0.125)
	m.set_shader_parameter("oriented_axis", false)
	m.set_shader_parameter("atlas_rect", row["rect"])
	m.set_shader_parameter("frame_range", row["frames"])
	m.set_shader_parameter("atlas_grade", row.get("grade", Vector2.ONE))
	m.set_meta("core_bound_kind", kind)


static func _seed(p: Vector3) -> float:
	return fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0)


static func _effective_factions(fx, only_factions: Array = []) -> Array:
	if not DEATH_VFX.lossless_perf2():
		return []
	var seen := {}
	if not only_factions.is_empty():
		for raw in only_factions:
			var f := FactionIds.canon(str(raw))
			if not f.is_empty():
				seen[f] = true
		var explicit := seen.keys()
		explicit.sort()
		return explicit
	if fx != null and "ships" in fx:
		for s in (fx.ships as Dictionary).values():
			if s == null:
				continue
			if s is Object and not is_instance_valid(s):
				continue
			var raw: String = str(s.get("faction", "")) if s is Dictionary else (str(s.faction) if "faction" in s else "")
			if not raw.is_empty():
				seen[FactionIds.canon(raw)] = true
	var out := seen.keys()
	out.sort()
	return out


static func warm_kinds_for(factions: Array = [], scoped := false) -> Array:
	if factions.is_empty():
		return [] if scoped else CORE_ATLASES.keys()
	var seen := {}
	for raw in factions:
		seen[FactionIds.canon(str(raw))] = true
	var kinds: Array = ["sunward_hit"]
	if seen.has("glasswrights"):
		kinds.append("glasswright")
	if seen.has("hullbreakers"):
		kinds.append("core_hullbreaker")
	if seen.has("eclipse"):
		kinds.append("core_eclipse")
	return kinds


static func _death_vfx_paths(factions: Array = [], scoped := false) -> Dictionary:
	var out := {}
	var seen := {}
	var stations := {}
	for raw in factions:
		var f := FactionIds.canon(str(raw))
		if f.is_empty():
			continue
		seen[f] = true
		stations[DEATH_VFX.asset_for_faction(f, true)] = true
	if seen.is_empty() and scoped:
		return out
	for asset: String in DEATH_VFX.ASSETS:
		var row: Dictionary = DEATH_VFX.ASSETS[asset]
		var afac := FactionIds.canon(str(row.get("faction", "")))
		if not seen.is_empty() and not seen.has(afac) and not stations.has(asset):
			continue
		var bucket := ATLAS_STOCK.COMMON_BUCKET if (stations.has(asset) and not seen.has(afac)) else afac
		for ch in row.get("channels", []):
			var path := DEATH_VFX.tex_path(asset, str(ch))
			out[path] = bucket
	return out


static func _rupture_paths(assets: Array) -> Array:
	var out: Array = []
	for asset in assets:
		var slots: Array = RUPTURE.MAPS.get(str(asset), [])
		for slot in slots:
			var path: String = RUPTURE.DIR + str(asset) + "_" + str(RUPTURE.FILES[slot]) + ".png"
			if ResourceLoader.exists(path, "Texture2D"):
				out.append(path)
	return out


# All atlas paths (path -> bucket) that warm_mats will use for `factions` (unscoped empty = gallery / all factions;
# scoped empty = weapon-only delta with 0 new factions, returning {}).
static func warm_paths_for(factions: Array = [], scoped := false) -> Dictionary:
	if scoped and factions.is_empty():
		return {}
	var out := {}
	var canon_facs: Array = []
	var scope_active := scoped
	if DEATH_VFX.lossless_perf2():
		for raw in factions:
			var f := FactionIds.canon(str(raw))
			if not f.is_empty() and not canon_facs.has(f):
				canon_facs.append(f)
		if scoped and canon_facs.is_empty():
			return out
	else:
		scope_active = false
	for kind in warm_kinds_for(canon_facs, scope_active):
		var bucket := _kind_bucket(str(kind))
		for ch in ["color", "flow", "thickness"]:
			out[_tex_path(str(kind), ch)] = bucket
	var dv_paths := _death_vfx_paths(canon_facs, scope_active)
	for p in dv_paths:
		out[p] = dv_paths[p]
	if (not scope_active and canon_facs.is_empty()) or "chorus" in canon_facs:
		for p in _rupture_paths(["tissue_tear"]):
			out[p] = "chorus"
	return out


# issue 2419 r4 / issue 3303 / issue 3562 / issue 4106: fx.warmup draws this material under the loading cover
# and warms faction-scoped core and Stage 2 death atlases through FxAtlasStock.
static func warm_mats(fx, only_factions: Array = []) -> Array:
	var facs := _effective_factions(fx, only_factions)
	for kind in warm_kinds_for(facs):
		var bucket := _kind_bucket(str(kind))
		for ch in ["color", "flow", "thickness"]:
			_load_tex(fx, _tex_path(str(kind), ch), bucket)
	var dv_paths := _death_vfx_paths(facs)
	for p in dv_paths:
		ATLAS_STOCK.fetch(str(p), str(dv_paths[p]))
	var m := _material(fx, "sunward_hit")
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("intensity", 0.01)
	var out: Array = [m, DEATH.BEATS.loom_material(fx)]
	out.append_array(DEATH_VFX.warm_mats(fx))
	out.append_array(MERIDIAN.warm_mats(fx))
	if facs.is_empty() or "chorus" in facs:
		for p in _rupture_paths(["tissue_tear"]):
			ATLAS_STOCK.fetch(str(p), "chorus")
		out.append_array(RUPTURE.warm_mats(fx, ["tissue_tear"]))
	return out


# Issue 4106: kept-stage delta/arrival warmup for newly joining factions.
static func warm_factions(fx, factions: Array) -> Array:
	if factions.is_empty():
		return []
	var facs := _effective_factions(fx, factions)
	if facs.is_empty():
		return []
	for kind in warm_kinds_for(facs):
		var bucket := _kind_bucket(str(kind))
		for ch in ["color", "flow", "thickness"]:
			_load_tex(fx, _tex_path(str(kind), ch), bucket)
	var dv_paths := _death_vfx_paths(facs)
	for p in dv_paths:
		ATLAS_STOCK.fetch(str(p), str(dv_paths[p]))
	var out: Array = []
	if "chorus" in facs:
		for p in _rupture_paths(["tissue_tear"]):
			ATLAS_STOCK.fetch(str(p), "chorus")
		out.append_array(RUPTURE.warm_mats(fx, ["tissue_tear"]))
	return out


# Issue 3019 run 4: the tear at the split is a spill of broken tissue chunks out of the gap, not one flat strand card.
static func rupture_tear(fx, look: Dictionary, p: Vector3, axis: Vector3, length: float, at: float,
		a: Node3D = null, a_local := Vector3.ZERO, b: Node3D = null, b_local := Vector3.ZERO) -> void:
	var split := is_instance_valid(a) and is_instance_valid(b)
	var along := axis.normalized() if not axis.is_zero_approx() else Vector3.UP
	var across := along.cross(Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT).normalized()
	var over := along.cross(across).normalized()
	var count := (5 if split else 3) if fx.quality != "low" else 2
	for i in count:
		var ang := TAU * (float(i) + 0.37 * sin(float(i) * 2.3 + p.x)) / float(count)
		var out := (across * cos(ang) + over * sin(ang) + along * (0.35 * sin(float(i) * 1.9 + p.z))).normalized()
		var piece := length * (0.075 + 0.03 * fposmod(float(i) * 0.618 + p.y, 1.0))
		# Issue 3887: a split tear's chunks spill from the two real torn faces in turn, never from the empty mid-gap.
		var socket := (a.to_global(a_local) if i % 2 == 0 else b.to_global(b_local)) if split else p + out * length * 0.05
		RUPTURE.chitin(fx, look.tissue, socket, out, piece, at + i * 0.012, (0.82 if split else 0.40)
			+ 0.08 * float(i % 3), out * length * (0.55 + 0.25 * float(i % 2)), null, "tear")


static func _material(fx, kind := "sunward_hit") -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(CORE_FLIPBOOK, 1, "#define COMPAT\n" if fx.compat else "", "mat core flipbook")
	if not DEATH_VFX.has_asset(kind):
		var bucket := _kind_bucket(kind)
		m.set_shader_parameter("atlas", _load_tex(fx, _tex_path(kind, "color"), bucket))
		m.set_shader_parameter("motion", _load_tex(fx, _tex_path(kind, "flow"), bucket))
		m.set_shader_parameter("thickness", _load_tex(fx, _tex_path(kind, "thickness"), bucket))
	_bind_atlas(fx, m, kind)
	return m


# One authored core flipbook picture. Record its origin in the hit or moving wreck's frame.
static func _body(fx, src, p: Vector3, at: float, life: float, world: float, floor_px: float, node_name: String, mode: float, push: Vector3,
		hot: Color, mid: Color, soot: float, soft: bool, power: float, frame = null, velocity := Vector3.ZERO,
		anchor: Node3D = null, atlas_kind := "sunward_hit") -> MeshInstance3D:
	var mi: MeshInstance3D = fx.pictures().take(fx, "core_body", func() -> ShaderMaterial: return _material(fx, atlas_kind), node_name, atlas_kind)
	var gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0
	fx.attach_picture(mi, anchor)
	if fx.has_method("lit_smoke"):
		fx.lit_smoke(mi)   # issue 4205: its soot takes the battle sun and the nearest combat lights
	fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), gen))
	mi.set_meta("fx_picture_kind", "core")
	mi.set_meta("core_atlas_kind", atlas_kind)
	mi.set_meta("gas_root", p)
	if frame is Transform3D: mi.set_meta("spawn_frame", frame)
	mi.extra_cull_margin = 100.0
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("afterglow", 1.0)   # pooled: a cooled late body never leaves its dimming on the next take
	m.set_shader_parameter("floor_after_cap", 0.0)   # pooled: only a wreck secondary's take holds the floor
	if not m.has_meta("core_bound_kind") or str(m.get_meta("core_bound_kind")) != atlas_kind:
		_bind_atlas(fx, m, atlas_kind)
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("heat_hold", minf(HEAT_HOLD, life * 0.34))
	m.set_shader_parameter("extent", world)
	m.set_shader_parameter("min_pixels", floor_px)
	m.set_shader_parameter("intensity", power)
	m.set_shader_parameter("calm_intensity", 1.0)
	m.set_shader_parameter("soft_flash", 1.0 if soft else 0.0)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("seed", fposmod(_seed(p), 1.0))
	m.set_shader_parameter("soot", soot)
	m.set_shader_parameter("punch", 1.0)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("push_dir", push.normalized() if push.length() > 0.01 else Vector3.UP)
	m.set_shader_parameter("hot_col", Vector3(hot.r, hot.g, hot.b))
	m.set_shader_parameter("mid_col", Vector3(mid.r, mid.g, mid.b))
	var metal: bool = mode == FLAME and ((src != null and SUBSTANCE.of(src.faction)["molten_fire"]) or atlas_kind == "core_station")
	m.set_shader_parameter("metal_fire", metal)
	var warm := mid.r > mid.b
	var ember := Color(mid.r * 0.45, mid.g * 0.16, mid.b * 0.12) if (mode == FLAME and warm) else mid * 0.35
	if metal:
		var rim_fac: String = src.faction if src != null else LOOK.FALLBACK
		var rim_arr: Variant = LOOK.of(rim_fac).get("death", {}).get("rim")
		var rim := Color(float(rim_arr[0]), float(rim_arr[1]), float(rim_arr[2])) if (rim_arr is Array and rim_arr.size() >= 3) else ember
		m.set_shader_parameter("metal_fire_ramp", PILOT.fire_ramp(hot, mid, rim))
	m.set_shader_parameter("ember_col", Vector3(ember.r, ember.g, ember.b))
	mi.global_position = p
	if is_instance_valid(src): fx.record_spawn(src, p, false, frame)
	return mi


# Size the painted flash, not the empty card around it. About 32 percent of
# the crop is bright at the peak. At camera 60 this matches the old cruiser
# core's target width before bloom, then grows by hull tier and flagship status.
static func sunward_scale(tier: String, flagship: bool, chain: float) -> Vector3:
	var row: Vector3 = {
		"small": Vector3(0.53, 0.44, 0.14), "destroyer": Vector3(0.66, 0.48, 0.16),
		"cruiser": Vector3(1.0, 0.58, 0.19), "capital": Vector3(1.23, 0.64, 0.21),
	}[tier]
	if flagship: row = Vector3(maxf(row.x * 1.16, 1.40), 0.68, 0.23)
	var cruiser_card := float(DEATH.CORE_FLASH_PX["cruiser"]) * (60.0 / 170.0) / 0.32
	if chain < 0.5: return Vector3(cruiser_card * row.x * chain, 0.30, 0.13)
	return Vector3(cruiser_card * row.x * chain, row.y * lerpf(0.84, 1.0, chain), row.z)


static func sunward_split_growth(tier: String) -> float:
	return {"small": 1.25, "destroyer": 1.40, "cruiser": 1.70, "capital": 1.85}[tier]


# Issue 2966 r10/r11: true draws a wreck secondary's flash card and fireball hot as before (a probe's before picture only).
static var wreck_secondary_hot := false


# Issue 3887 (R2): a wreck secondary passes the wreck's heat. `pale` (under half heat) books no flash; `cooling` dims the
# card's glow (afterglow) and the light smoothly; `floor_px` holds the drawn card at the secondary's own size, never
# under the playbook's 75 px floor (the old beat clamp drew a cruiser's smallest card at 140 x 1.95 x 0.24 = 65.5 px).
static func sunward_chain_blast(fx, s, p: Vector3, n: Vector3, frame, tier: String, chain: float, tint: Color,
		tell: bool, anchor: Node3D = null, seam_index := -1, pale := false, cooling := 1.0, floor_px := 0.0) -> bool:
	var size := sunward_scale(tier, s.flagship, chain)
	var width := size.x * DEATH.STAGING_UNITS_PER_PIXEL
	if tell:
		width = minf(width, float(s.hull.L) * 0.18)
	var role := "tell_seam_pop" if tell else "seam_secondary"
	var dur := 0.24 if tell else minf(size.y, 0.56)
	var beat := clampf(chain * (0.72 if tell else 0.85), 0.24, 0.72)
	var bright := not pale and sunward_flash_ok(fx, p, size.x, dur if tell else size.z, false, width)
	var hot_fire := bright and (tell or wreck_secondary_hot)
	var flash_life := size.z if bright else (0.24 if tell else 0.48)
	var mi := DEATH_VFX.emit_sunward_seam_blast(fx, s, p, n, fx.now, tier, beat, not hot_fire, frame,
		anchor, role, seam_index, dur, floor_px, cooling)
	if mi == null:
		return false
	if tell and fx.quality != "low":
		PILOT.draw(fx, PILOT.HIT, "sparks", p, n, fx.now, width, 0.20, 0.85, 0.0, not bright, s,
			null, Vector3.ZERO, frame, true, true)
	var base := (1.8 if bright else 0.85) if tell else (7.0 if hot_fire else 2.0)
	var power := base * clampf(cooling, 0.0, 1.0)
	fx.light(p, fx.now, flash_life, power, tint, 0 if hot_fire or (tell and bright) else 3,
		DEATH.CORE_LIGHT_REACH[tier] * chain, bright)
	if not tell and s.has_meta("death_secondary_lights"):
		(s.get_meta("death_secondary_lights") as Array).append([fx.now, power, base])
	return true


# Issue 3887 (R3): the CORE_FLIPBOOK card's drawn size in pixels at view depth `depth` (the vertex shader's sizing,
# mirrored for checks): extent or pixel floor, under the hull cap, then lifted to floor_after_cap. `fov` is the
# camera's vertical field of view in degrees at a 1080 px tall frame.
static func drawn_px(extent: float, min_pixels: float, max_extent: float, floor_after_cap: float, depth: float,
		fov := 45.0) -> float:
	var per_px := 2.0 * maxf(depth, 0.01) * tan(deg_to_rad(fov) * 0.5) / 1080.0
	var size := maxf(extent, min_pixels * per_px)
	if max_extent > 0.0: size = minf(size, max_extent)
	if floor_after_cap > 0.0: size = maxf(size, floor_after_cap * per_px)
	return size / per_px


static func sunward_flash_ok(fx, p: Vector3, px: float, life: float, hero: bool, width := 0.0) -> bool:
	var booked_px := px / WEAP.BURST_PX_K
	var world := width if width > 0.0 else px * DEATH.STAGING_UNITS_PER_PIXEL
	return fx.flash_at(p, fx.now, world / WEAP.BURST_PX_K, booked_px, life, false, hero)


# Kept for the authored pilot bench. Runtime deaths use the same authored core flipbook path.
static func big_core(fx, src, p: Vector3, frame, tier: String, n: Vector3, _wreck: Node3D = null) -> void:
	death_body(fx, src, p, n, fx.now, tier, fx.reduce_flashing, frame)


static func death_pixels(tier: String) -> float:
	return HEAVY_HIT_PX * float(DEATH_SCALE[tier])


# Deaths and follow-on pops size the canonical Stage 2 RTX 5080 death flipbooks. A cruiser and capital
# clear the largest heavy-hit floor, even when the beat uses the calm lane.
static func death_body(fx, src, p: Vector3, n: Vector3, at: float, tier: String,
		soft: bool, frame = null, beat := 1.0, duration := DEATH_LIFE, faction := LOOK.FALLBACK,
		station := false, anchor: Node3D = null, cooling := 1.0, floor_px := 0.0) -> void:
	if not station and (src.faction if src != null else faction) == "chorus": return  # Tissue ruptures, it does not burn.
	var scale := float(DEATH_SCALE[tier]) * beat
	var px := death_pixels(tier) * beat
	var vel := Vector3.ZERO
	# Issue 3887: a body anchored on a wreck piece rides it; the old ship's drift would carry it off the piece.
	# Issue 4256: half the drift the hull broke with, so a late cut's body does not regain the pre-death drift.
	if src != null and not is_instance_valid(anchor):
		vel = DEATH.held_velocity(fx, src) * 0.5
	hit_body(fx, src, p, n, at, duration, px, soft, 1.0 if soft else 3.8,
		Color.WHITE, false, 0.0, frame, "", scale, vel, faction, tier, beat, anchor, station, cooling, floor_px)


# The authored fire/energy body of a staged hit (torpedo, shell) or death core: same pool name
# (fx_staged_body / fx_death_core), clock, size and intensity values, backed by Blender flipbooks.
static func hit_body(fx, src, centre: Vector3, n: Vector3, at: float, duration: float, body_px: float, soft: bool, power: float,
		_contact: Color, energy: bool, flash_px := 0.0, frame = null, hit_profile := "",
		death_scale := 0.0, velocity := Vector3.ZERO, fallback_faction := LOOK.FALLBACK, death_tier := "", death_beat := 0.0,
		anchor: Node3D = null, station := false, cooling := 1.0, floor_px := 0.0) -> void:
	var faction: String = src.faction if src != null else fallback_faction
	var is_death := death_scale > 0.0
	# Issue 3303 run 2: station falls always burn in warm industrial FLAME mode regardless of holder faction.
	var mode := FLAME if station else _mode(faction, is_death)
	var atlas_kind := _atlas_kind(faction, mode, is_death, death_tier, station)
	var mid := LOOK.core(LOOK.FALLBACK) if station else LOOK.core(faction)
	var hot := mid.lerp(Color.WHITE, 0.58)
	var soot := 0.0  # Gas belongs to the shared plume, never the core card.
	var life: float = minf(duration, 0.66)
	if energy: life = minf(duration, 0.36)
	var layered := not is_death and hit_profile.is_empty()
	var world: float = body_px * DEATH.STAGING_UNITS_PER_PIXEL * (1.1 if layered else 1.0)
	if src != null and layered: world = minf(world, float(src.hull.L) * 0.42)
	var booked: float = flash_px * DEATH.STAGING_UNITS_PER_PIXEL if flash_px > 0.0 else INF
	world = minf(world, booked)
	if src != null and is_death:
		world = minf(world, float(src.hull.L) * DEATH_BODY_MAX_L * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0))
	var hull_cap := 0.0
	if src != null and is_death:
		hull_cap = float(src.hull.L) * DEATH_BODY_MAX_L * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0)

	elif station and is_death:
		var st_cap := 22.0 * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0)
		world = minf(world, st_cap)
		hull_cap = st_cap
	var mi := _body(fx, src, centre, at, life, world, body_px * (0.8 if layered else 1.0), "fx_death_core" if is_death else "fx_staged_body", mode, n, hot, mid, soot, soft, power, frame, velocity, anchor, atlas_kind)
	if is_death:
		mi.set_meta("death_core_tier", death_tier)
		mi.set_meta("death_core_beat", death_beat)
		if DEATH_VFX.has_asset(atlas_kind):
			mi.set_meta("death_vfx_asset", atlas_kind)
			mi.set_meta("death_vfx_stage", 2)
			mi.set_meta("death_vfx_role", "station_fall" if station else "death_core")
			if faction == "meridian" and not station:
				mi.set_meta("meridian_layer", "arc_blast")
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("afterglow", clampf(cooling, 0.0, 1.0))
	m.set_shader_parameter("max_extent", hull_cap)
	# Issue 3887 (R3): a wreck secondary never draws under the playbook's 75 px floor at any view depth; the shader lifts
	# it after the hull cap (floor_after_cap), so a card already larger keeps its size
	m.set_shader_parameter("floor_after_cap", floor_px if is_death else 0.0)
	if floor_px > 0.0 and src != null and src.has_meta("death_secondary_cards"):
		(src.get_meta("death_secondary_cards") as Array).append([at, body_px, world, hull_cap, cooling, floor_px])
	m.set_shader_parameter("lifetime", duration if duration <= 0.70 else life)
	m.set_shader_parameter("impact_star", hit_profile == "star")
	m.set_shader_parameter("impact_tight", hit_profile == "tight")
	if not energy and mode == FLAME and layered:
		m.set_shader_parameter("punch", 1.7)
		m.set_shader_parameter("extent", minf(world * 1.25, booked))
