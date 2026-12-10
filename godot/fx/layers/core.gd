extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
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
""" + SH.COMMON + PILOT.METAL_FIRE_GRADE + """
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D motion : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
#ifndef COMPAT
uniform sampler2D core_depth : hint_depth_texture, filter_nearest;
#endif
uniform float born = 0.0;
uniform float lifetime = 0.66;
uniform float heat_hold = 0.20;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float max_extent = 0.0;   // issue 3064 run 3: a death core's hull cap, which the pixel floor cannot pass (0: none)
uniform float intensity = 3.8;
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
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	// Keep slight depth clearance on the struck plate without hiding behind the hull.
	view_c.z += min(extent * 0.04, 0.30);
	particle_depth = -view_c.z;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	if (max_extent > 0.0) { size = min(size, max_extent); }
	float sp = seed * 6.2831853;
	vec2 local = vec2(VERTEX.x * cos(sp) - VERTEX.y * sin(sp), VERTEX.x * sin(sp) + VERTEX.y * cos(sp));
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
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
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
	vec3 normal = normalize(vec3(-dx * 18.0, dy * 18.0, 0.55));
	vec3 sun = normalize((VIEW_MATRIX * vec4(0.45, 0.70, 0.55, 0.0)).xyz);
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
	if (mode < 0.5) {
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
	ALBEDO = col;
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
	if station:
		return "core_station"
	if death and tier == "wing":
		return "core_wing"
	if mode == GLASS:
		return "glasswright"
	if faction == "deathless":
		return "core_eclipse"
	if faction == "corsair":
		return "core_hullbreaker"
	if death and faction == "hegemony":
		if tier == "capital": return "meridian_capital"
		if tier in ["small", "destroyer"]: return "meridian_small"
		return "meridian_cruiser"
	return "sunward_hit"


static func _tex_path(kind: String, channel: String) -> String:
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	return "res://fx/atlases/" + str(row["prefix"]) + "_" + channel + ".png"


static func _load_tex(fx, path: String) -> Texture2D:
	var cache: Dictionary = fx.dstate.get("core_atlases", {})
	if not cache.has(path):
		cache[path] = load(path)
		fx.dstate["core_atlases"] = cache
	return cache[path] as Texture2D


static func _bind_atlas(fx, m: ShaderMaterial, kind: String) -> void:
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	m.set_shader_parameter("atlas", _load_tex(fx, _tex_path(kind, "color")))
	m.set_shader_parameter("motion", _load_tex(fx, _tex_path(kind, "flow")))
	m.set_shader_parameter("thickness", _load_tex(fx, _tex_path(kind, "thickness")))
	m.set_shader_parameter("atlas_rect", row["rect"])
	m.set_shader_parameter("frame_range", row["frames"])
	m.set_shader_parameter("atlas_grade", row.get("grade", Vector2.ONE))


static func _seed(p: Vector3) -> float:
	return fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0)


# issue 2419 r4 / issue 3303: fx.warmup draws this material under the loading cover and preloads all core atlases.
static func warm_mats(fx) -> Array:
	for kind in CORE_ATLASES:
		for ch in ["color", "flow", "thickness"]:
			_load_tex(fx, _tex_path(kind, ch))
	var m := _material(fx, "sunward_hit")
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("intensity", 0.01)
	return [m] + MERIDIAN.warm_mats(fx) + RUPTURE.warm_mats(fx, ["tissue_tear"])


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
		RUPTURE.chitin(fx, look.tissue, p + out * length * 0.05, out, piece, at + i * 0.012, (0.82 if split else 0.40)
			+ 0.08 * float(i % 3), out * length * (0.55 + 0.25 * float(i % 2)), null, "tear")


static func _material(fx, kind := "sunward_hit") -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(CORE_FLIPBOOK, 1, "#define COMPAT\n" if fx.compat else "", "mat core flipbook")
	m.set_shader_parameter("atlas", _load_tex(fx, _tex_path(kind, "color")))
	m.set_shader_parameter("motion", _load_tex(fx, _tex_path(kind, "flow")))
	m.set_shader_parameter("thickness", _load_tex(fx, _tex_path(kind, "thickness")))
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	m.set_shader_parameter("atlas_rect", row["rect"])
	m.set_shader_parameter("frame_range", row["frames"])
	m.set_shader_parameter("atlas_grade", row.get("grade", Vector2.ONE))
	return m


# One authored core flipbook picture. Record its origin in the hit or moving wreck's frame.
static func _body(fx, src, p: Vector3, at: float, life: float, world: float, floor_px: float, node_name: String, mode: float, push: Vector3,
		hot: Color, mid: Color, soot: float, soft: bool, power: float, frame = null, velocity := Vector3.ZERO,
		anchor: Node3D = null, atlas_kind := "sunward_hit") -> MeshInstance3D:
	var mi: MeshInstance3D
	if is_instance_valid(anchor) and anchor.is_inside_tree():
		mi = MeshInstance3D.new()
		mi.name = node_name
		mi.mesh = fx.pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = _material(fx, atlas_kind)
		anchor.add_child(mi)
		fx.later(at + life + 0.1, fx.free_effect.bind(weakref(mi)))
	else:
		mi = fx.picture("core_body", func() -> ShaderMaterial: return _material(fx, atlas_kind), node_name)
		fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	mi.set_meta("fx_picture_kind", "core")
	mi.set_meta("core_atlas_kind", atlas_kind)
	mi.set_meta("gas_root", p)
	if frame is Transform3D: mi.set_meta("spawn_frame", frame)
	mi.extra_cull_margin = 100.0
	var m := mi.material_override as ShaderMaterial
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
	var metal: bool = mode == FLAME and ((src != null and WEAP._metal_hit(src.faction)) or atlas_kind == "core_station")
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


static func sunward_chain_blast(fx, s, p: Vector3, n: Vector3, frame, tier: String, chain: float, tint: Color, tell: bool) -> bool:
	if PILOT.bindings(PILOT.HIT, "flash").is_empty() or PILOT.bindings(PILOT.HIT, "core").is_empty(): return false
	var size := sunward_scale(tier, s.flagship, chain)
	var width := size.x * DEATH.STAGING_UNITS_PER_PIXEL
	if tell:
		width = minf(width, float(s.hull.L) * 0.18)
	# Same booking envelope as the gun. One decision for the flash, baked hot
	# core and fireball together. Only the split can use the hero slot.
	var bright := sunward_flash_ok(fx, p, size.x, size.z, false, width)
	# Issue 2966 r10 (Neon look r9: a 255-white orb on the stern nozzle at split + 2.0 s). Traced on a headless replay of
	# the pilot row: the still lands 0.003 s after a wreck secondary ignites there (fx_death.gd _secondary_on, the only
	# caller with tell off). Drawn bright, its fireball at intensity 3.8 sat on the 4.2 flash card and both clipped to a
	# white ball, and its 7.0 light flooded the open stern rooms. A secondary keeps its flash (route B, RULEBOOK 6.3:
	# booked and drawn bright for its 0.13 s, so staging and the comfort counter are unchanged), but its fireball burns
	# in the calm lane (intensity 1: orange fire, then gas, R529) under the 2.0 light, so no white ball holds on a wreck.
	var hot_fire := bright and (tell or wreck_secondary_hot)
	# Issue 2966 r11 (Neon look r10: the orb held, 10,104 px over 220 at split + 2.0 s, and grew a new one on split_aft
	# c60): run 10 calmed only the fireball. The pilot still lands 0.003 s after the secondary ignites, when the bright
	# flash card (intensity 4.2, the full booked width) is at its peak: a flat milky disc clipped by the deck behind it.
	# A wreck secondary's flash card now draws in the calm lane as well (intensity 1, soft_flash). The flash is still
	# booked bright above, so staging and the comfort counter are unchanged; only its picture is calm on a wreck.
	var flash_life := size.z if bright else (0.24 if tell else 0.48)
	PILOT.impact_blast(fx, s, p, n, fx.now, width, size.x, flash_life, not hot_fire, false, frame, null, true)
	var fire_share := 0.70 if tell else PILOT.IMPACT_FIRE_SHARE
	PILOT.death_fireball(fx, s, p, n, width * fire_share, size.x * fire_share,
		not hot_fire, frame, null, Vector3.ZERO, 0.16 if tell else size.y)
	if tell and fx.quality != "low":
		PILOT.draw(fx, PILOT.HIT, "sparks", p, n, fx.now, width, 0.20, 0.85, 0.0, not bright, s,
			null, Vector3.ZERO, frame, true, true)
	var power := (1.8 if bright else 0.85) if tell else (7.0 if hot_fire else 2.0)
	fx.light(p, fx.now, flash_life, power, tint, 0 if hot_fire or (tell and bright) else 3,
		DEATH.CORE_LIGHT_REACH[tier] * chain, bright)
	return true


static func sunward_flash_ok(fx, p: Vector3, px: float, life: float, hero: bool, width := 0.0) -> bool:
	var booked_px := px / WEAP.BURST_PX_K
	var world := width if width > 0.0 else px * DEATH.STAGING_UNITS_PER_PIXEL
	return fx.flash_at(p, fx.now, world / WEAP.BURST_PX_K, booked_px, life, false, hero)


# Kept for the authored pilot bench. Runtime deaths use the same authored core flipbook path.
static func big_core(fx, src, p: Vector3, frame, tier: String, n: Vector3, _wreck: Node3D = null) -> void:
	death_body(fx, src, p, n, fx.now, tier, fx.reduce_flashing, frame)


static func death_pixels(tier: String) -> float:
	return HEAVY_HIT_PX * float(DEATH_SCALE[tier])


# Deaths and follow-on pops size the same authored core flipbook. A cruiser and capital
# clear the largest heavy-hit floor, even when the beat uses the calm lane.
static func death_body(fx, src, p: Vector3, n: Vector3, at: float, tier: String,
		soft: bool, frame = null, beat := 1.0, duration := DEATH_LIFE, faction := LOOK.FALLBACK,
		station := false) -> void:
	if not station and (src.faction if src != null else faction) == "chorus": return  # Tissue ruptures, it does not burn.
	# Issue 3139 (Neon 3116 Gap A): a dying Meridian hull pops as its baked capacitor pop, never the GUTTER glow ball.
	if MERIDIAN.active(src):
		MERIDIAN.pop(fx, src, p, n, at, soft, frame, beat)
		return
	var scale := float(DEATH_SCALE[tier]) * beat
	var px := death_pixels(tier) * beat
	var vel: Vector3 = src.get_meta("death_velocity", Vector3.ZERO) * 0.5 if src != null else Vector3.ZERO
	# The authored Glasswright split is stored light, not a competing fire or gas source.
	if not station and beat == 1.0 and duration == DEATH_LIFE and PILOT.death_key(src) == PILOT.GLASS:
		if PILOT.draw(fx, PILOT.GLASS, "core", p, n, at, src.hull.L * 0.72, 0.65,
				2.1, 38.0, soft, src, null, vel, frame, true) != null: return
	hit_body(fx, src, p, n, at, duration, px, soft, 1.0 if soft else 3.8,
		Color.WHITE, false, 0.0, frame, "", scale, vel, faction, tier, beat, null, station)


# The authored fire/energy body of a staged hit (torpedo, shell) or death core: same pool name
# (fx_staged_body / fx_death_core), clock, size and intensity values, backed by Blender flipbooks.
static func hit_body(fx, src, centre: Vector3, n: Vector3, at: float, duration: float, body_px: float, soft: bool, power: float,
		_contact: Color, energy: bool, flash_px := 0.0, frame = null, hit_profile := "",
		death_scale := 0.0, velocity := Vector3.ZERO, fallback_faction := LOOK.FALLBACK, death_tier := "", death_beat := 0.0,
		anchor: Node3D = null, station := false) -> void:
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
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("max_extent", hull_cap)
	m.set_shader_parameter("lifetime", duration if duration <= 0.70 else life)
	m.set_shader_parameter("impact_star", hit_profile == "star")
	m.set_shader_parameter("impact_tight", hit_profile == "tight")
	if not energy and mode == FLAME and layered:
		m.set_shader_parameter("punch", 1.7)
		m.set_shader_parameter("extent", minf(world * 1.25, booked))
