extends RefCounted
# Issue 3563 / Issue 3569 (Combat VFX Stage 2): runtime playback for the 7 signed-off RTX 5080
# Cycles OPTIX 4x4 combat flipbook atlases under res://fx/atlases/combat/.
#
# Two shader variants preserve exact physical contrast per combat role:
#   - Volumetric alpha (blend_mix): kinetic impact, heavy muzzle, ordnance trail exhaust, and
#     heavy-hit breach plume keep dense dark charcoal/gunmetal smoke contrast alongside hot HDR
#     molten/Mach cores, lit by baked normal maps (where present) and optical-flow interpolation.
#   - Emissive additive (blend_add): energy impact, shield impact ripple, and shield break shatter
#     glow crisply with HDR pop and normal-map facet/rim specular glints, with zero dark card edge.
#
# All GPU shaders and loaded textures live on fx (zero script-level GPU statics) and release cleanly
# on fx.release(). Deterministic position/time hashing avoids shifting fx.rng.

const SH := preload("res://fx/fx_shaders.gd")
const LOOK := preload("res://fx/faction_look.gd")

const ATLAS_DIR := "res://fx/atlases/combat/"
const MANIFEST_PATH := "res://fx/atlases/combat/bake_manifest.json"
const GRID_DIM := 4
const FRAME_COUNT := 16

const ASSET_IDS := [
	"wpn_impact_kinetic_core",
	"wpn_impact_energy_core",
	"wpn_muzzle_flash_heavy",
	"shield_impact_ripple",
	"shield_break_shatter",
	"wpn_trail_exhaust_plume",
	"heavy_hit_breach_plume",
]

const SPECS := {
	"wpn_impact_kinetic_core": {
		"blend": "mix",
		"has_normal": true,
		"directional": 1.0,
		"anchor_shift": 0.14,
		"aspect_x": 0.92,
		"heat_boost": 1.45,
		"tint_mix": 0.22,
	},
	"wpn_impact_energy_core": {
		"blend": "add",
		"has_normal": false,
		"directional": 0.0,
		"anchor_shift": 0.0,
		"aspect_x": 1.0,
		"heat_boost": 1.60,
		"tint_mix": 0.60,
	},
	"wpn_muzzle_flash_heavy": {
		"blend": "mix",
		"has_normal": false,
		"directional": 1.0,
		"anchor_shift": 0.16,
		"aspect_x": 0.88,
		"heat_boost": 1.55,
		"tint_mix": 0.20,
	},
	"shield_impact_ripple": {
		"blend": "add",
		"has_normal": true,
		"directional": 0.0,
		"anchor_shift": 0.0,
		"aspect_x": 1.0,
		"heat_boost": 1.50,
		"tint_mix": 0.68,
	},
	"shield_break_shatter": {
		"blend": "add",
		"has_normal": true,
		"directional": 0.0,
		"anchor_shift": 0.0,
		"aspect_x": 1.0,
		"heat_boost": 1.70,
		"tint_mix": 0.65,
	},
	"wpn_trail_exhaust_plume": {
		"blend": "mix",
		"has_normal": false,
		"directional": 1.0,
		"anchor_shift": 0.18,
		"aspect_x": 0.78,
		"heat_boost": 1.20,
		"tint_mix": 0.18,
	},
	"heavy_hit_breach_plume": {
		"blend": "mix",
		"has_normal": true,
		"directional": 1.0,
		"anchor_shift": 0.14,
		"aspect_x": 0.94,
		"heat_boost": 1.35,
		"tint_mix": 0.16,
	},
}

const SHADER_VOLUMETRIC := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D motion : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
uniform sampler2D normal_atlas : filter_linear, repeat_disable;
#ifndef COMPAT
uniform sampler2D combat_depth : hint_depth_texture, filter_nearest;
#endif
uniform float born = 0.0;
uniform float lifetime = 0.45;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float intensity = 1.0;
uniform float opacity = 1.0;
uniform float directional = 1.0;
uniform float anchor_shift = 0.14;
uniform float aspect_x = 1.0;
uniform float spin = 0.0;
uniform float use_normal_map = 0.0;
uniform float heat_boost = 1.35;
uniform float tint_mix = 0.20;
uniform float soft_flash = 0.0;
uniform float calm_intensity = 0.65;
uniform vec3 axis_world = vec3(0.0, 1.0, 0.0);
uniform vec3 velocity = vec3(0.0);
uniform vec3 tint = vec3(1.0);
varying float elapsed;
varying float particle_depth;
varying vec2 card_right;
varying vec2 card_up;

vec2 cell_uv(vec2 uv, float frame) {
	return (vec2(mod(frame, 4.0), floor(frame / 4.0)) + clamp(uv, vec2(0.001), vec2(0.999))) / 4.0;
}

void vertex() {
	elapsed = max(scene_t - born, 0.0);
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * elapsed;
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	particle_depth = -view_c.z;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	vec2 axis_v = (VIEW_MATRIX * vec4(axis_world, 0.0)).xy;
	axis_v = length(axis_v) > 0.01 ? normalize(axis_v) : vec2(0.0, 1.0);
	card_up = mix(vec2(sin(spin), cos(spin)), axis_v, directional);
	card_right = vec2(card_up.y, -card_up.x);
	vec2 offset = (card_right * (VERTEX.x * aspect_x) + card_up * (VERTEX.y + anchor_shift * directional)) * size;
	POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
}

void fragment() {
	float age = clamp(elapsed / max(lifetime, 0.001), 0.0, 1.0);
	float live_calm = fx_calm;
	float softened = max(soft_flash, live_calm);
	float power = mix(intensity, min(intensity, calm_intensity), live_calm);
	float frame = age * 15.0;
	float a = floor(frame);
	float b = min(a + 1.0, 15.0);
	float blend = fract(frame);
	vec2 uv = UV;
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	vec3 sun = normalize((VIEW_MATRIX * vec4(0.45, 0.70, 0.55, 0.0)).xyz);
	vec3 n_view;
	if (use_normal_map > 0.5) {
		vec3 nm = mix(texture(normal_atlas, ua).rgb, texture(normal_atlas, ub).rgb, blend) * 2.0 - 1.0;
		n_view = normalize(vec3(card_right * nm.x + card_up * nm.y, max(nm.z, 0.15)));
	} else {
		vec2 e = vec2(1.0 / float(textureSize(thickness, 0).x), 0.0);
		float dx = texture(thickness, ua + e.xy).r - texture(thickness, ua - e.xy).r;
		float dy = texture(thickness, ua + e.yx).r - texture(thickness, ua - e.yx).r;
		n_view = normalize(vec3((card_up * dy - card_right * dx) * 22.0, 0.55));
	}
	float ndotl = max(dot(n_view, sun), 0.0);
	float rim = smoothstep(0.1, 1.0, clamp(1.0 - max(n_view.z, 0.0), 0.0, 1.0));
	float lit = 0.54 + 0.58 * ndotl + 0.16 * rim;
	float heat = clamp(thick.b, 0.0, 1.0);
	vec3 base_col = gas.rgb;
	vec3 smoke_col = base_col * lit;
	float luma = dot(base_col, vec3(0.2126, 0.7152, 0.0722));
	vec3 tinted_hot = mix(base_col, tint * max(luma * 1.35, 0.25) + base_col * 0.35, tint_mix);
	float hot_gain = 1.0 + heat * heat_boost * power * mix(1.0, 0.55, softened);
	ALBEDO = mix(smoke_col, tinted_hot * hot_gain, heat) * fx_gain;
	float fade = 1.0 - smoothstep(0.76, 1.0, age);
	float soft = 1.0;
#ifndef COMPAT
	float z = texture(combat_depth, SCREEN_UV).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	soft = clamp((-hit.z / hit.w - particle_depth) / max(extent * 0.08, 0.04), 0.0, 1.0);
#endif
	float alive = elapsed < lifetime ? 1.0 : 0.0;
	ALPHA = clamp(gas.a * fade * soft * opacity * alive, 0.0, 1.0);
}
"""

const SHADER_EMISSIVE := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D motion : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
uniform sampler2D normal_atlas : filter_linear, repeat_disable;
#ifndef COMPAT
uniform sampler2D combat_depth : hint_depth_texture, filter_nearest;
#endif
uniform float born = 0.0;
uniform float lifetime = 0.45;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float intensity = 1.0;
uniform float opacity = 1.0;
uniform float directional = 1.0;
uniform float anchor_shift = 0.0;
uniform float aspect_x = 1.0;
uniform float spin = 0.0;
uniform float use_normal_map = 0.0;
uniform float heat_boost = 1.50;
uniform float tint_mix = 0.60;
uniform float soft_flash = 0.0;
uniform float calm_intensity = 0.65;
uniform vec3 axis_world = vec3(0.0, 1.0, 0.0);
uniform vec3 velocity = vec3(0.0);
uniform vec3 tint = vec3(1.0);
varying float elapsed;
varying float particle_depth;
varying vec2 card_right;
varying vec2 card_up;

vec2 cell_uv(vec2 uv, float frame) {
	return (vec2(mod(frame, 4.0), floor(frame / 4.0)) + clamp(uv, vec2(0.001), vec2(0.999))) / 4.0;
}

void vertex() {
	elapsed = max(scene_t - born, 0.0);
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * elapsed;
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	particle_depth = -view_c.z;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	vec2 axis_v = (VIEW_MATRIX * vec4(axis_world, 0.0)).xy;
	axis_v = length(axis_v) > 0.01 ? normalize(axis_v) : vec2(0.0, 1.0);
	card_up = mix(vec2(sin(spin), cos(spin)), axis_v, directional);
	card_right = vec2(card_up.y, -card_up.x);
	vec2 offset = (card_right * (VERTEX.x * aspect_x) + card_up * (VERTEX.y + anchor_shift * directional)) * size;
	POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
}

void fragment() {
	float age = clamp(elapsed / max(lifetime, 0.001), 0.0, 1.0);
	float live_calm = fx_calm;
	float softened = max(soft_flash, live_calm);
	float power = mix(intensity, min(intensity, calm_intensity), live_calm);
	float frame = age * 15.0;
	float a = floor(frame);
	float b = min(a + 1.0, 15.0);
	float blend = fract(frame);
	vec2 uv = UV;
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	vec3 sun = normalize((VIEW_MATRIX * vec4(0.45, 0.70, 0.55, 0.0)).xyz);
	float spec = 0.0;
	if (use_normal_map > 0.5) {
		vec3 nm = mix(texture(normal_atlas, ua).rgb, texture(normal_atlas, ub).rgb, blend) * 2.0 - 1.0;
		vec3 n_view = normalize(vec3(card_right * nm.x + card_up * nm.y, max(nm.z, 0.15)));
		vec3 half_v = normalize(sun + vec3(0.0, 0.0, 1.0));
		float ndoth = max(dot(n_view, half_v), 0.0);
		float s2 = ndoth * ndoth;
		spec = s2 * s2 * 0.65;
	}
	float luma = dot(gas.rgb, vec3(0.2126, 0.7152, 0.0722));
	float heat = clamp(thick.b, 0.0, 1.0);
	vec3 tinted = mix(gas.rgb, tint * max(luma * 1.45, 0.30) + gas.rgb * 0.35, tint_mix);
	vec3 glint = mix(tint, vec3(1.0), 0.55) * spec * (0.45 + 0.55 * heat);
	float fade = 1.0 - smoothstep(0.72, 1.0, age);
	float soft = 1.0;
#ifndef COMPAT
	float z = texture(combat_depth, SCREEN_UV).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	soft = clamp((-hit.z / hit.w - particle_depth) / max(extent * 0.08, 0.04), 0.0, 1.0);
#endif
	float alive = elapsed < lifetime ? 1.0 : 0.0;
	float cov = clamp(gas.a * fade * soft * opacity * alive, 0.0, 1.0);
	float env = mix(1.0, 0.62, softened);
	ALBEDO = (tinted * (0.85 + heat * heat_boost) + glint) * power * env * fx_gain * cov;
	ALPHA = 1.0;
}
"""


static func clear_static() -> void:
	pass


static func atlas_path(asset_id: String, channel: String) -> String:
	return ATLAS_DIR + asset_id + "/" + asset_id + "_" + channel + ".png"


static func has_asset(asset_id: String) -> bool:
	if not SPECS.has(asset_id):
		return false
	var spec: Dictionary = SPECS[asset_id]
	if not ResourceLoader.exists(atlas_path(asset_id, "color")):
		return false
	if not ResourceLoader.exists(atlas_path(asset_id, "flow")):
		return false
	if not ResourceLoader.exists(atlas_path(asset_id, "thickness")):
		return false
	if bool(spec["has_normal"]) and not ResourceLoader.exists(atlas_path(asset_id, "normal")):
		return false
	return true


static func _cached_tex(fx, path: String) -> Texture2D:
	var cache: Dictionary = fx.dstate.get_or_add("combat_vfx_textures", {})
	if cache.has(path):
		return cache[path] as Texture2D
	var tex := load(path) as Texture2D
	cache[path] = tex
	return tex


static func material(fx, asset_id: String) -> ShaderMaterial:
	var spec: Dictionary = SPECS[asset_id]
	var blend_mode := String(spec["blend"])
	var defs := "#define COMPAT\n" if fx.compat else ""
	var m: ShaderMaterial = fx.mat(SHADER_EMISSIVE if blend_mode == "add" else SHADER_VOLUMETRIC, 2, defs, "combat vfx " + blend_mode)
	var stem := ATLAS_DIR + asset_id + "/" + asset_id
	var tex_color := _cached_tex(fx, stem + "_color.png")
	var tex_flow := _cached_tex(fx, stem + "_flow.png")
	var tex_thick := _cached_tex(fx, stem + "_thickness.png")
	var use_norm := bool(spec["has_normal"])
	var tex_norm := _cached_tex(fx, stem + "_normal.png") if use_norm else tex_thick
	m.set_shader_parameter("atlas", tex_color)
	m.set_shader_parameter("motion", tex_flow)
	m.set_shader_parameter("thickness", tex_thick)
	m.set_shader_parameter("normal_atlas", tex_norm)
	m.set_shader_parameter("use_normal_map", 1.0 if use_norm else 0.0)
	m.set_shader_parameter("directional", float(spec["directional"]))
	m.set_shader_parameter("anchor_shift", float(spec["anchor_shift"]))
	m.set_shader_parameter("aspect_x", float(spec["aspect_x"]))
	m.set_shader_parameter("heat_boost", float(spec["heat_boost"]))
	m.set_shader_parameter("tint_mix", float(spec["tint_mix"]))
	m.set_meta("combat_vfx_mat", true)
	return m


static func is_combat_mat(m: Material) -> bool:
	return m != null and m.has_meta("combat_vfx_mat")


static func warm_mats(fx) -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for asset_id in ASSET_IDS:
		if not has_asset(asset_id):
			continue
		var m := material(fx, asset_id)
		m.set_shader_parameter("born", fx.now)
		m.set_shader_parameter("intensity", 0.01)
		m.set_shader_parameter("opacity", 0.01)
		out.append(m)
	return out


static func _det_spin(p: Vector3, at: float) -> float:
	return fposmod(p.dot(Vector3(0.17, 0.71, 0.31)) + at * 1.37, 1.0) * TAU


static func _retire_attached(ref: WeakRef) -> void:
	var node = ref.get_ref()
	if is_instance_valid(node):
		(node as Node3D).visible = false
		node.queue_free()


static func draw(fx, asset_id: String, p: Vector3, axis: Vector3, at: float, size: float, life: float,
		col: Color, power := 1.15, velocity := Vector3.ZERO, opacity := 1.0, px := 0.0,
		anchor: Node3D = null, thin := true) -> bool:
	if fx.quality == "low" or not p.is_finite() or size <= 0.0 or life <= 0.0 or not has_asset(asset_id):
		return false
	var director = fx.get("director")
	if thin and director != null and not director.keep("flipbook", p):
		return false
	var spec: Dictionary = SPECS[asset_id]
	var blend_mode := String(spec["blend"])
	var dir_n := axis.normalized() if axis.length_squared() > 1e-6 else Vector3.UP
	var spin := _det_spin(p, at)
	var attach_ok := is_instance_valid(anchor) and anchor.is_inside_tree()
	var local_p := Vector3.ZERO
	var local_axis := dir_n
	if attach_ok:
		var inv: Transform3D = anchor.global_transform.affine_inverse()
		local_p = inv * p
		local_axis = (inv.basis * dir_n).normalized()
	fx.later(at, func l_combat_vfx() -> void:
		var mi: MeshInstance3D
		var attached := attach_ok and is_instance_valid(anchor) and anchor.is_inside_tree()
		var live_axis := (anchor.global_transform.basis * local_axis).normalized() if attached else dir_n
		if attached:
			mi = MeshInstance3D.new()
			mi.name = "fx_combat_" + asset_id
			mi.mesh = fx.pictures().quad
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.material_override = material(fx, asset_id)
			mi.position = local_p
			anchor.add_child(mi)
			fx.later(at + life + 0.02, _retire_attached.bind(weakref(mi)))
		else:
			mi = fx.picture("combat_vfx|" + asset_id, func() -> ShaderMaterial: return material(fx, asset_id), "fx_combat_" + asset_id)
			mi.global_position = p
			fx.later(at + life + 0.02, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
		mi.set_meta("combat_vfx_asset", asset_id)
		mi.set_meta("combat_vfx_blend", blend_mode)
		mi.set_meta("fx_picture_kind", "combat_vfx")
		mi.extra_cull_margin = size * 2.5 + velocity.length() * life
		var m := mi.material_override as ShaderMaterial
		# Pooled pictures reset non-texture uniforms in fx_pool.Pictures.give(); set all spec uniforms each draw.
		m.set_shader_parameter("use_normal_map", 1.0 if bool(spec["has_normal"]) else 0.0)
		m.set_shader_parameter("directional", float(spec["directional"]))
		m.set_shader_parameter("anchor_shift", float(spec["anchor_shift"]))
		m.set_shader_parameter("aspect_x", float(spec["aspect_x"]))
		m.set_shader_parameter("heat_boost", float(spec["heat_boost"]))
		m.set_shader_parameter("tint_mix", float(spec["tint_mix"]))
		m.set_shader_parameter("born", at)
		m.set_shader_parameter("lifetime", life)
		m.set_shader_parameter("extent", size * fx.unit)
		m.set_shader_parameter("min_pixels", px)
		m.set_shader_parameter("intensity", power)
		m.set_shader_parameter("opacity", opacity)
		m.set_shader_parameter("axis_world", live_axis)
		m.set_shader_parameter("velocity", velocity)
		m.set_shader_parameter("tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("spin", spin)
		m.set_shader_parameter("soft_flash", 1.0 if fx.reduce_flashing else 0.0)
		m.set_shader_parameter("calm_intensity", minf(power, 0.75))
	)
	return true


# ---------------------------------------------------------------- live combat role entry points

static func kinetic_impact(fx, target, p: Vector3, n: Vector3, axis: Vector3, at: float, k: float,
		heavy: float, fam: String, col: Color, attach := false) -> bool:
	var dir := axis.normalized() if axis.length_squared() > 1e-4 else n
	var size := (1.85 if fam == "flak" else 2.85) * clampf(heavy, 0.55, 1.85) * k
	var life := 0.36 if fam == "flak" else 0.52
	var power := 1.15 if fam == "flak" else 1.30
	var px := 12.0 if fam == "flak" else 18.0
	var anchor: Node3D = target._dmg_root if attach and target != null and target.get("_dmg_root") != null else null
	return draw(fx, "wpn_impact_kinetic_core", p + n * 0.14 * k, dir, at, size, life, col, power,
		dir * 0.65 * k * fx.unit, 0.94, px, anchor, true)


static func energy_impact(fx, target, p: Vector3, n: Vector3, at: float, k: float, w: int,
		col: Color, lk: String, attach := false) -> bool:
	var scale: float = [0.0, 0.78, 1.05, 1.35][clampi(w, 1, 3)]
	var beam := lk in ["lance", "ion", "pulsar", "doom", "nlance", "needle"]
	var size := (2.65 if beam else 2.25) * scale * k
	var life := 0.42 if beam else 0.34
	var power := 1.35 if beam else 1.25
	var px := 16.0 if beam else 14.0
	var anchor: Node3D = target._dmg_root if attach and target != null and target.get("_dmg_root") != null else null
	return draw(fx, "wpn_impact_energy_core", p + n * 0.16 * k, n, at, size, life, col, power,
		Vector3.ZERO, 0.95, px, anchor, true)


static func heavy_muzzle(fx, p: Vector3, dir: Vector3, at: float, col: Color, k: float, w: int, src = null) -> bool:
	var scale: float = [0.0, 0.78, 1.05, 1.35][clampi(w, 1, 3)]
	var faction := String(src.faction) if src != null else ""
	var op := 0.78 if faction == "voidsworn" else 0.94
	var size := 2.45 * scale * k
	return draw(fx, "wpn_muzzle_flash_heavy", p + dir * 0.25 * k, dir, at + 0.008, size, 0.28, col, 1.35,
		dir * 2.2 * k * fx.unit, op, 14.0, null, true)


static func shield_ripple(fx, p: Vector3, n: Vector3, at: float, k: float, spread: float, life: float,
		col: Color, torp: bool, light: bool) -> bool:
	var size := clampf(spread * 0.34, 1.6 * k, 7.8 * k)
	if torp:
		size = maxf(size, 4.4 * k)
	elif light:
		size = minf(size, 2.2 * k)
	var dur := clampf(life * 0.65, 0.28, 0.68)
	var power := 1.45 if torp else (0.95 if light else 1.25)
	var px := 22.0 if torp else (10.0 if light else 15.0)
	return draw(fx, "shield_impact_ripple", p + n * 0.18 * k, n, at, size, dur, col, power,
		Vector3.ZERO, 0.92, px, null, true)


static func shield_break(fx, p: Vector3, n: Vector3, at: float, k: float, col: Color, size := 3.2, life := 0.56) -> bool:
	var dur := maxf(life, 0.48)
	var sz := maxf(size * 1.15, 2.8 * k)
	var power := 1.55 * (0.65 if fx.reduce_flashing else 1.0)
	return draw(fx, "shield_break_shatter", p + n * 0.16 * k, n, at, sz, dur, col, power,
		n * 1.4 * k * fx.unit, 0.96, 20.0, null, false)


static func trail_exhaust(fx, p: Vector3, aft_dir: Vector3, at: float, k: float, col: Color, lk: String,
		ignition := false, extent_override := -1.0) -> bool:
	var rocket := lk == "rockets"
	var size := extent_override if extent_override > 0.0 else (2.15 if ignition else 1.65) * (0.88 if rocket else 1.15) * k
	# Keep ignition lifetime cleanly finished before the first flight wake begins (zero active overlap).
	var life := (0.17 if rocket else 0.19) if ignition else (0.20 if rocket else 0.22)
	var power := 1.25 if ignition else 1.05
	var op := 0.92 if rocket else 0.84
	return draw(fx, "wpn_trail_exhaust_plume", p, aft_dir, at, size, life, col, power,
		aft_dir * (2.6 if ignition else 1.6) * k * fx.unit, op, 9.0, null, true)


static func breach_plume(fx, target, p: Vector3, n: Vector3, at: float, k: float, response: Dictionary,
		attach := false) -> bool:
	if int(response.get("gas_kind", 0)) != 7:
		return false
	var faction := String(response.get("faction", LOOK.FALLBACK))
	var smoke_amt := LOOK.smoke(faction)
	if smoke_amt <= 0.0:
		return false
	var size := clampf(3.4 * k * sqrt(smoke_amt), 1.6 * k, 7.2 * k)
	if target != null and target.get("hull") != null:
		size = minf(size, float(target.hull.L) * 0.36)
	var life := 1.45
	var col := LOOK.core(faction)
	var anchor: Node3D = target._dmg_root if attach and target != null and target.get("_dmg_root") != null else null
	return draw(fx, "heavy_hit_breach_plume", p + n * 0.12 * k, n, at, size, life, col, 1.25,
		n * 0.55 * k * fx.unit, clampf(0.88 * smoke_amt, 0.55, 0.96), 14.0, anchor, true)
