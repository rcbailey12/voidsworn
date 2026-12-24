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
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const SHIELDED_FACTIONS := ["sunward", "hullbreakers", "meridian", "glasswrights"]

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
	# Issue 4154: thrown splinters and embers, one card a hull substance (data/impact_substances.json names them; drawn by
	# fx.motes). Not in ASSET_IDS: a card is warmed only for a faction on the board and lives in that faction's atlas bucket.
	# anchor_shift puts the baked contact, 0.9 of a 4 unit tile below centre, on the struck point.
	"motes_scrap": {"faction": "hullbreakers", "blend": "mix", "has_normal": false, "directional": 1.0,
		"anchor_shift": 0.225, "aspect_x": 1.0, "heat_boost": 1.30, "tint_mix": 0.25},
	"motes_machined_steel": {"faction": "meridian", "blend": "mix", "has_normal": false, "directional": 1.0,
		"anchor_shift": 0.225, "aspect_x": 1.0, "heat_boost": 0.95, "tint_mix": 0.20},
	"motes_crystal": {"faction": "glasswrights", "blend": "mix", "has_normal": false, "directional": 1.0,
		"anchor_shift": 0.225, "aspect_x": 1.0, "heat_boost": 0.45, "tint_mix": 0.12},
	"motes_obsidian": {"faction": "eclipse", "blend": "mix", "has_normal": false, "directional": 1.0,
		"anchor_shift": 0.225, "aspect_x": 1.0, "heat_boost": 1.25, "tint_mix": 0.25},
	"motes_tissue": {"faction": "chorus", "blend": "mix", "has_normal": false, "directional": 1.0,
		"anchor_shift": 0.225, "aspect_x": 1.0, "heat_boost": 0.35, "tint_mix": 0.15},
}

const SHADER_VOLUMETRIC := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
""" + SH.COMMON + SH.SMOKE_LIGHT + """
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
uniform float surface_mode = 0.0;
uniform vec2 dome_curve = vec2(0.0);
uniform float max_extent = 0.0;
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
	vec3 smoke_wp = centre;
	smoke_sun = normalize((VIEW_MATRIX * vec4(smoke_sun_dir, 0.0)).xyz);
	for (int i = 0; i < 4; i++) {
		smoke_lights[i] = smoke_card_light(smoke_wp, smoke_lpos[i], VIEW_MATRIX);
	}
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	vec2 axis_v = (VIEW_MATRIX * vec4(axis_world, 0.0)).xy;
	axis_v = length(axis_v) > 0.01 ? normalize(axis_v) : vec2(0.0, 1.0);
	card_up = mix(vec2(sin(spin), cos(spin)), axis_v, directional);
	card_right = vec2(card_up.y, -card_up.x);
	if (surface_mode > 0.5) {
		if (max_extent > 0.001) {
			size = min(size, max_extent);
		}
		vec2 lxy = vec2(VERTEX.x * aspect_x, VERTEX.y) * size;
		float sag = clamp(0.5 * (lxy.x * lxy.x * dome_curve.x + lxy.y * lxy.y * dome_curve.y), size * -0.45, size * 0.45);
		vec3 wp = (MODEL_MATRIX * vec4(lxy.x, lxy.y, -sag, 1.0)).xyz + velocity * elapsed;
		vec3 vw = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
		particle_depth = -vw.z;
		POSITION = PROJECTION_MATRIX * vec4(vw, 1.0);
	} else {
		particle_depth = -view_c.z;
		vec2 offset = (card_right * (VERTEX.x * aspect_x) + card_up * (VERTEX.y + anchor_shift * directional)) * size;
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
	}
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
	float in_uv = 1.0;
	if (surface_mode > 0.5) {
		float cs = cos(spin);
		float sn = sin(spin);
		vec2 c = UV - vec2(0.5);
		uv = vec2(c.x * cs - c.y * sn, c.x * sn + c.y * cs) + vec2(0.5);
		in_uv = 1.0 - smoothstep(0.43, 0.5, length(c));   // a round edge: no square corner ever shows on the skin
	}
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	vec3 sun = smoke_sun;   // issue 4205: the battle sun (SH.SMOKE_LIGHT)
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
	vec3 smoke_col = base_col * lit * smoke_light(n_view, 1.0 - thick.r);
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
	ALPHA = clamp(gas.a * fade * soft * opacity * alive * in_uv, 0.0, 1.0);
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
uniform float surface_mode = 0.0;
uniform vec2 dome_curve = vec2(0.0);
uniform float max_extent = 0.0;
uniform vec3 axis_world = vec3(0.0, 1.0, 0.0);
uniform vec3 velocity = vec3(0.0);
uniform vec3 tint = vec3(1.0);
uniform vec3 smoke_sun_dir = vec3(0.45, 0.70, 0.55);   // issue 4466: the board's sun, bound by draw() (default as SH.SMOKE_LIGHT)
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
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	vec2 axis_v = (VIEW_MATRIX * vec4(axis_world, 0.0)).xy;
	axis_v = length(axis_v) > 0.01 ? normalize(axis_v) : vec2(0.0, 1.0);
	card_up = mix(vec2(sin(spin), cos(spin)), axis_v, directional);
	card_right = vec2(card_up.y, -card_up.x);
	if (surface_mode > 0.5) {
		if (max_extent > 0.001) {
			size = min(size, max_extent);
		}
		vec2 lxy = vec2(VERTEX.x * aspect_x, VERTEX.y) * size;
		float sag = clamp(0.5 * (lxy.x * lxy.x * dome_curve.x + lxy.y * lxy.y * dome_curve.y), size * -0.45, size * 0.45);
		vec3 wp = (MODEL_MATRIX * vec4(lxy.x, lxy.y, -sag, 1.0)).xyz + velocity * elapsed;
		vec3 vw = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
		particle_depth = -vw.z;
		POSITION = PROJECTION_MATRIX * vec4(vw, 1.0);
	} else {
		particle_depth = -view_c.z;
		vec2 offset = (card_right * (VERTEX.x * aspect_x) + card_up * (VERTEX.y + anchor_shift * directional)) * size;
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
	}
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
	float in_uv = 1.0;
	if (surface_mode > 0.5) {
		float cs = cos(spin);
		float sn = sin(spin);
		vec2 c = UV - vec2(0.5);
		uv = vec2(c.x * cs - c.y * sn, c.x * sn + c.y * cs) + vec2(0.5);
		in_uv = 1.0 - smoothstep(0.43, 0.5, length(c));   // a round edge: no square corner ever shows on the skin
	}
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	vec3 sun = normalize((VIEW_MATRIX * vec4(smoke_sun_dir, 0.0)).xyz);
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
	float cov = clamp(gas.a * fade * soft * opacity * alive * in_uv, 0.0, 1.0);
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
	for channel in _channels(asset_id):
		if not ResourceLoader.exists(atlas_path(asset_id, channel), "Texture2D"):
			return false
	return true


static func _channels(asset_id: String) -> Array:
	var out := ["color", "flow", "thickness"]
	if bool(SPECS[asset_id]["has_normal"]):
		out.append("normal")
	return out


static func _bucket(asset_id: String) -> String:
	return str(SPECS[asset_id].get("faction", ATLAS_STOCK.COMMON_BUCKET))


static func _cached_tex(fx, path: String, bucket := ATLAS_STOCK.COMMON_BUCKET) -> Texture2D:
	if fx != null and "dstate" in fx:
		var cache: Dictionary = fx.dstate.get_or_add("combat_vfx_textures", {})
		if cache.has(path) and cache[path] is Texture2D:
			return cache[path] as Texture2D
		var tex := ATLAS_STOCK.fetch(path, bucket)
		cache[path] = tex
		return tex
	return ATLAS_STOCK.fetch(path, bucket)


static func material(fx, asset_id: String) -> ShaderMaterial:
	var spec: Dictionary = SPECS[asset_id]
	var blend_mode := String(spec["blend"])
	var defs := "#define COMPAT\n" if fx.compat else ""
	var m: ShaderMaterial = fx.mat(SHADER_EMISSIVE if blend_mode == "add" else SHADER_VOLUMETRIC, 2, defs, "combat vfx " + blend_mode)
	var bucket := _bucket(asset_id)
	var tex_color := _cached_tex(fx, atlas_path(asset_id, "color"), bucket)
	var tex_flow := _cached_tex(fx, atlas_path(asset_id, "flow"), bucket)
	var tex_thick := _cached_tex(fx, atlas_path(asset_id, "thickness"), bucket)
	var use_norm := bool(spec["has_normal"])
	var tex_norm := _cached_tex(fx, atlas_path(asset_id, "normal"), bucket) if use_norm else tex_thick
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


static func wanted_assets(fx = null, only_factions: Array = [], only_loadout: Array = []) -> Array:
	var explicit := not only_factions.is_empty() or not only_loadout.is_empty()
	var has_ships: bool = fx != null and ("ships" in fx) and not (fx.ships as Dictionary).is_empty()
	if not explicit and not has_ships:
		return ASSET_IDS.duplicate()
	var facs := {}
	var has_shield := false
	var has_smoke := false
	var has_combustion_ordnance := false
	var has_kinetic := false
	var has_energy := false
	var has_heavy_muzzle := false
	if explicit:
		for raw in only_factions:
			var f := FactionIds.canon(str(raw))
			if f.is_empty():
				continue
			facs[f] = true
			if f in SHIELDED_FACTIONS:
				has_shield = true
		for w in only_loadout:
			if not (w is Array) or (w as Array).size() < 3:
				continue
			var wf := FactionIds.canon(str(w[0]))
			var wkind := str(w[1])
			var wid := str(w[2])
			if not wf.is_empty():
				facs[wf] = true
			if wkind in ["battery", "flak"] or wid in ["macro", "auto", "junk", "scatter", "flak", "hbattery", "battery", "autocannon", "turret"]:
				has_kinetic = true
				has_heavy_muzzle = true
			if wkind in ["lance", "bio"] or wid in ["laser", "turbo", "hturbo", "ion", "lance", "shard", "pulsar", "nlance", "doom", "bioplasma", "gauss"]:
				has_energy = true
			if wkind == "torp" and wf in ["sunward", "hullbreakers"]:
				has_combustion_ordnance = true
	else:
		for s in (fx.ships as Dictionary).values():
			if s == null:
				continue
			if s is Object and not is_instance_valid(s):
				continue
			var raw_f: Variant = s.get("faction", "") if s is Dictionary else (s.faction if "faction" in s else "")
			var f := FactionIds.canon(str(raw_f))
			if not f.is_empty():
				facs[f] = true
				if f in SHIELDED_FACTIONS:
					has_shield = true
			var sh: bool = bool(s.get("shielded", false)) if s is Dictionary else ("shielded" in s and bool(s.shielded))
			if sh:
				has_shield = true
	for f in facs:
		var fstr := str(f)
		if LOOK.smoke(fstr) > 0.0:
			has_smoke = true
		if fstr in ["sunward", "hullbreakers"]:
			has_combustion_ordnance = true
		if fstr in ["sunward", "hullbreakers", "meridian"]:
			has_kinetic = true
			has_heavy_muzzle = true
		if fstr in ["sunward", "meridian", "chorus", "glasswrights", "eclipse"]:
			has_energy = true
	var out: Array = []
	if has_kinetic:
		out.append("wpn_impact_kinetic_core")
	if has_energy:
		out.append("wpn_impact_energy_core")
	if has_heavy_muzzle:
		out.append("wpn_muzzle_flash_heavy")
	if has_shield:
		out.append("shield_impact_ripple")
		out.append("shield_break_shatter")
	if has_combustion_ordnance:
		out.append("wpn_trail_exhaust_plume")
	if has_smoke:
		out.append("heavy_hit_breach_plume")
	if out.is_empty():
		return ASSET_IDS.duplicate()
	for f in facs:
		var card := SUBSTANCE.card(str(f))
		if not card.is_empty() and not out.has(card):
			out.append(card)
	return out


static func warm_paths_for(fx = null, only_factions: Array = [], only_loadout: Array = []) -> Dictionary:
	var out := {}
	for asset_id in wanted_assets(fx, only_factions, only_loadout):
		var aid := str(asset_id)
		if not has_asset(aid):
			continue
		for channel in _channels(aid):
			out[atlas_path(aid, channel)] = _bucket(aid)
	return out


static func warm_mats(fx, only_factions: Array = [], only_loadout: Array = []) -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for asset_id in wanted_assets(fx, only_factions, only_loadout):
		var aid := str(asset_id)
		if not has_asset(aid):
			continue
		var m := material(fx, aid)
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


static func surface_patch_mesh(fx) -> Mesh:
	if not fx.dstate.has("surface_patch_mesh"):
		var q := fx.pictures().quad.duplicate() as QuadMesh
		q.subdivide_width = 6
		q.subdivide_depth = 6
		fx.dstate["surface_patch_mesh"] = q
	return fx.dstate["surface_patch_mesh"] as Mesh


# Issue 4174: the curved shield patch as a hit draws it (its own mesh, surface_mode on). The warm-up drew both shield cards
# on the flat quad only, so the patch was built in the frame of the first shield hit. quiet is for a fight under way: the
# stand-ins then have no size, light or opacity. Returns the stand-ins it made.
const SHIELD_PATCHES := ["shield_impact_ripple", "shield_break_shatter"]


static func warm_patch(fx, parent: Node3D, only_factions: Array = [], only_loadout: Array = [], quiet := false) -> int:
	if fx == null or fx.quality == "low":
		return 0
	var made := 0
	var wanted := wanted_assets(fx, only_factions, only_loadout)
	for aid: String in SHIELD_PATCHES:
		if not aid in wanted or not has_asset(aid):
			continue
		var m := material(fx, aid)
		var faint := 0.0 if quiet else 0.01
		var reach: float = (0.0001 if quiet else 0.02) * fx.unit
		for row in [["born", fx.now], ["lifetime", 0.5], ["extent", reach], ["max_extent", reach], ["min_pixels", 0.0],
				["intensity", faint], ["opacity", faint], ["calm_intensity", faint], ["surface_mode", 1.0],
				["dome_curve", Vector2(0.1, 0.1)], ["axis_world", Vector3.UP]]:
			m.set_shader_parameter(row[0], row[1])
		var mi := MeshInstance3D.new()
		mi.name = "fx_warm_shield_patch"
		mi.mesh = surface_patch_mesh(fx)
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(float(made) - 0.5, 2.5, 0.0) * fx.unit
		parent.add_child(mi)
		made += 1
	return made


# Issue 4149: how a drawn shield skin bends around a contact, read from the collision mesh it was built with: one ray down
# the contact's normal, then four more a patch's reach away. The patch tilts at most SKIN_TILT toward the skin, bends
# either way (a waist is a saddle), and shrinks until its corners lie within SKIN_FIT of the skin (hull units).
const SKIN_FIT := 0.12
const SKIN_TILT := 0.24
const SKIN_TRIES := 7
const SKIN_TAPS := [Vector2(1.0, 0.0), Vector2(-1.0, 0.0), Vector2(0.0, 1.0), Vector2(0.0, -1.0)]
const SKIN_CORNERS := [Vector2(1.0, 1.0), Vector2(-1.0, 1.0), Vector2(-1.0, -1.0), Vector2(1.0, -1.0)]


# How far below the contact's plane the skin lies at `uv` (INF: no skin there). `lift` is where the ray starts.
static func _skin_drop(skin: TriangleMesh, at: Vector3, frame: Basis, uv: Vector2, lift: float) -> float:
	var hit := skin.intersect_ray(at + frame * Vector3(uv.x, uv.y, lift), -frame.z)
	return INF if hit.is_empty() else (at - (hit["position"] as Vector3)).dot(frame.z)


static func _skin_taps(skin: TriangleMesh, at: Vector3, frame: Basis, reach: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for uv: Vector2 in SKIN_TAPS:
		out.append(_skin_drop(skin, at, frame, uv * reach, reach + 0.2))
		if is_inf(out[-1]):
			return PackedFloat32Array()
	return out


static func _skin_fit(target, lp: Vector3, ln: Vector3, lt1: Vector3, reach: float) -> Dictionary:
	var skin := target.get("_shield_tm") as TriangleMesh
	if skin == null:
		return {}
	var offset: Vector3 = target._shield_contact_offset
	var at := lp - offset
	var mid := skin.intersect_ray(at + ln * 0.6, -ln)
	if mid.is_empty():
		return {}
	at = mid["position"]
	var flat := Basis(lt1, ln.cross(lt1).normalized(), ln)
	var ext := reach
	var best := {}
	for _try in SKIN_TRIES:
		var half := ext * 0.5        # the patch is a unit quad: its corners sit half an extent out on both axes
		var tap := half * 0.8
		ext *= 0.78                  # the next try, if this one does not lie flat enough
		var drops := _skin_taps(skin, at, flat, tap)
		if drops.is_empty():
			continue
		# lean the patch to the skin's mean slope there, then read the bend in the leaned frame
		var lean := (Vector2(drops[0] - drops[1], drops[2] - drops[3]) / (2.0 * tap)).limit_length(SKIN_TILT)
		var up := (flat.z + flat.x * lean.x + flat.y * lean.y).normalized()
		var side := (flat.x - up * flat.x.dot(up)).normalized()
		var frame := Basis(side, up.cross(side).normalized(), up)
		drops = _skin_taps(skin, at, frame, tap)
		if drops.is_empty():
			continue
		var curve := Vector2(drops[0] + drops[1], drops[2] + drops[3]) / (tap * tap)
		var want := clampf(0.5 * half * half * (curve.x + curve.y), half * -0.9, half * 0.9)   # as the shader clamps it
		var off := 0.0
		for uv: Vector2 in SKIN_CORNERS:
			off = maxf(off, absf(_skin_drop(skin, at, frame, uv * half, half + 0.2) - want))
		best = {"lp": at + offset, "ln": up, "lt1": side, "curve": curve, "max_extent": half * 2.0}
		if off <= SKIN_FIT:
			break
	return best


static func shield_surface_frame(target, p: Vector3, n: Vector3) -> Dictionary:
	var wn := n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
	var eps := 0.025
	if target != null and is_instance_valid(target.get("root")) and target.get("hull") != null and target.hull.has_method("shield_radii"):
		var xf: Transform3D = target.xf()
		var inv: Transform3D = xf.affine_inverse()
		var sc: Vector3 = target.hull.shield_centre()
		var rad: Vector3 = target.hull.shield_radii()
		var rx := maxf(rad.x, 0.1)
		var ry := maxf(rad.y, 0.1)
		var rz := maxf(rad.z, 0.1)
		var lp_s: Vector3 = (inv * p) - sc
		var ln: Vector3 = (inv.basis * wn).normalized() if wn.length_squared() > 1e-6 else Vector3.ZERO
		if ln.length_squared() < 1e-6:
			ln = Vector3(lp_s.x / (rx * rx), lp_s.y / (ry * ry), lp_s.z / (rz * rz)).normalized()
		if lp_s.length_squared() > 1e-6 and ln.dot(lp_s) < 0.0:
			ln = -ln
		var ref := Vector3.RIGHT if absf(ln.x) < 0.9 else Vector3.UP
		var lt2 := ln.cross(ref).normalized()
		var lt1 := lt2.cross(ln).normalized()
		var grad := Vector3(lp_s.x / (rx * rx), lp_s.y / (ry * ry), lp_s.z / (rz * rz))
		var gl := maxf(grad.length(), 1e-4)
		var k1 := clampf((lt1.x * lt1.x / (rx * rx) + lt1.y * lt1.y / (ry * ry) + lt1.z * lt1.z / (rz * rz)) / gl, 0.0, 2.0)
		var k2 := clampf((lt2.x * lt2.x / (rx * rx) + lt2.y * lt2.y / (ry * ry) + lt2.z * lt2.z / (rz * rz)) / gl, 0.0, 2.0)
		var k_max := maxf(maxf(k1, k2), 0.01)
		var r_min := minf(ry, rz)
		var max_ext := clampf(minf(1.55 / k_max, r_min * 1.9), 1.4, rad.length() * 0.72)
		# the fitted skin is what the ship draws; the egg's own curve above stays for a ship without one
		var skin := _skin_fit(target, lp_s, ln, lt1, max_ext)
		if not skin.is_empty():
			lp_s = skin["lp"]
			ln = skin["ln"]
			lt1 = skin["lt1"]
			k1 = (skin["curve"] as Vector2).x
			k2 = (skin["curve"] as Vector2).y
			max_ext = skin["max_extent"]
		var world_n := (xf.basis * ln).normalized()
		var wt1 := (xf.basis * lt1).normalized()
		var wt2 := world_n.cross(wt1).normalized()
		wt1 = wt2.cross(world_n).normalized()
		var wp: Vector3 = xf * (lp_s + sc) + world_n * eps
		return {
			"pos": wp, "basis": Basis(wt1, wt2, world_n), "normal": world_n,
			"curve": Vector2(k1, k2), "max_extent": max_ext,
			"lp": lp_s + sc, "ln": ln, "lt1": lt1, "has_target": true,
		}
	var ref_w := Vector3.RIGHT if absf(wn.x) < 0.9 else Vector3.UP
	var wt2_w := wn.cross(ref_w).normalized()
	var wt1_w := wt2_w.cross(wn).normalized()
	return {
		"pos": p + wn * eps, "basis": Basis(wt1_w, wt2_w, wn), "normal": wn,
		"curve": Vector2.ZERO, "max_extent": 0.0,
		"lp": Vector3.ZERO, "ln": wn, "lt1": wt1_w, "has_target": false,
	}


static func register_surface_follower(fx, mi: MeshInstance3D, target, frame: Dictionary, t1: float) -> void:
	if not bool(frame.get("has_target", false)) or target == null:
		return
	var followers: Array = fx.dstate.get_or_add("shield_surface_followers", [])
	followers.append({
		"mi": mi,
		"gen": int(mi.get_meta("pic_gen", 0)),
		"target": weakref(target),
		"lp": frame["lp"],
		"ln": frame["ln"],
		"lt1": frame["lt1"],
		"t1": t1,
	})


static func _combat_batch(fx, asset_id: String):
	var batches = fx.get("flip_batches")
	if batches == null or not SPECS.has(asset_id):
		return null
	var key := "combat_vfx|" + asset_id
	if not batches.has(key):
		var spec: Dictionary = SPECS[asset_id]
		var blend_mode := String(spec["blend"])
		var src := SHADER_EMISSIVE if blend_mode == "add" else SHADER_VOLUMETRIC
		var m := material(fx, asset_id)
		var routed := m.has_meta("route")
		batches[key] = FLIPS.CombatBatch.new(fx, asset_id, 128, src, blend_mode, null if routed else m)
	var b = batches[key]
	return b if b.ok else null


static func warm_batches(fx, only_factions: Array = [], only_loadout: Array = []) -> void:
	if fx == null or fx.quality == "low":
		return
	var director = fx.get("director")
	if director == null or not director.enabled:
		return
	var at := Vector3.ZERO
	if is_instance_valid(fx.camera) and fx.camera.is_inside_tree():
		at = fx.camera.global_transform * Vector3(0.0, 0.0, -30.0 * fx.unit)
	for asset_id in wanted_assets(fx, only_factions, only_loadout):
		var aid := str(asset_id)
		if not has_asset(aid):
			continue
		var spec: Dictionary = SPECS[aid]
		if String(spec["blend"]) == "add" and aid in ["shield_impact_ripple", "shield_break_shatter"]:
			continue
		var cb = _combat_batch(fx, aid)
		if cb != null:
			cb.emit(at, fx.now, 0.5, 0.02 * fx.unit, 0.0, 0.01, Vector3.UP, Vector3.ZERO, Color.WHITE, 0.01, 0.0, 0.0)


static func _register_attached_follower(fx, mi: MeshInstance3D, gen: int, anchor: Node3D,
		local_p: Vector3, local_axis: Vector3, t1: float) -> void:
	var followers: Array = fx.dstate.get_or_add("combat_attached_followers", [])
	followers.append({
		"mi": mi,
		"gen": gen,
		"anchor": weakref(anchor),
		"lp": local_p,
		"la": local_axis,
		"t1": t1,
	})


static func update_surface_followers(fx) -> void:
	var now: float = fx.now
	var followers: Array = fx.dstate.get("shield_surface_followers", [])
	# Issue 4308: both lists close up in place, in order, instead of filling a new array every step.
	if not followers.is_empty():
		var kept := 0
		for entry in followers:
			var mi = entry["mi"]
			if not is_instance_valid(mi) or not (mi as MeshInstance3D).visible:
				continue
			var cur_gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else -1
			if cur_gen != int(entry["gen"]) or now >= float(entry["t1"]):
				continue
			var tgt = (entry["target"] as WeakRef).get_ref()
			if tgt == null or tgt.gone or not is_instance_valid(tgt.root):
				continue
			var xf: Transform3D = tgt.xf()
			var wn: Vector3 = (xf.basis * (entry["ln"] as Vector3)).normalized()
			var wt1: Vector3 = (xf.basis * (entry["lt1"] as Vector3)).normalized()
			var wt2: Vector3 = wn.cross(wt1).normalized()
			wt1 = wt2.cross(wn).normalized()
			var wp: Vector3 = xf * (entry["lp"] as Vector3) + wn * 0.025
			(mi as MeshInstance3D).global_transform = Transform3D(Basis(wt1, wt2, wn), wp)
			mi.set_meta("shield_surface_normal", wn)
			mi.set_meta("shield_surface_pos", wp)
			followers[kept] = entry
			kept += 1
		followers.resize(kept)
	var attached: Array = fx.dstate.get("combat_attached_followers", [])
	if not attached.is_empty():
		var kept_a := 0
		var pics = fx.dstate.get("pics")
		for entry in attached:
			var mi = entry["mi"]
			if not is_instance_valid(mi) or not (mi as MeshInstance3D).visible:
				continue
			var cur_gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else -1
			var want_gen := int(entry["gen"])
			if cur_gen != want_gen or now >= float(entry["t1"]):
				continue
			var anc = (entry["anchor"] as WeakRef).get_ref()
			if anc == null or not is_instance_valid(anc) or not (anc as Node3D).is_inside_tree() or not (anc as Node3D).is_visible_in_tree():
				if pics != null:
					pics.give(mi as MeshInstance3D, want_gen, fx)
				continue
			var axf: Transform3D = (anc as Node3D).global_transform
			(mi as MeshInstance3D).global_position = axf * (entry["lp"] as Vector3)
			var m := (mi as MeshInstance3D).material_override as ShaderMaterial
			if m != null:
				m.set_shader_parameter("axis_world", (axf.basis * (entry["la"] as Vector3)).normalized())
			attached[kept_a] = entry
			kept_a += 1
		attached.resize(kept_a)


static func release_surface_followers(fx) -> void:
	fx.dstate.erase("shield_surface_followers")
	fx.dstate.erase("combat_attached_followers")


static func draw(fx, asset_id: String, p: Vector3, axis: Vector3, at: float, size: float, life: float,
		col: Color, power := 1.15, velocity := Vector3.ZERO, opacity := 1.0, px := 0.0,
		anchor: Node3D = null, thin := true, surface_target = null, surface_conformal := false, low_ok := false) -> bool:
	# issue 4212 (RULEBOOK 6.9a): Low keeps the thrown substance cards (motes_*, warmed for Low by fx/layers/debris.gd), so a
	# Low hit stays authored instead of falling back to code embers. A caller that has no other picture on Low (the repair
	# energy on the wounds) opts in with low_ok; its material is warmed for Low by debris.warm_mats too.
	if (fx.quality == "low" and not low_ok and not asset_id.begins_with("motes_")) or not p.is_finite() or size <= 0.0 or life <= 0.0 or not has_asset(asset_id):
		return false
	var director = fx.get("director")
	if thin and director != null and not director.keep("flipbook", p):
		return false
	var spec: Dictionary = SPECS[asset_id]
	var blend_mode := String(spec["blend"])
	var dir_n := axis.normalized() if axis.length_squared() > 1e-6 else Vector3.UP
	var spin := _det_spin(p, at)
	var use_surface := surface_conformal and blend_mode == "add"
	var sframe: Dictionary = shield_surface_frame(surface_target, p, dir_n) if use_surface else {}
	var attach_ok := not use_surface and is_instance_valid(anchor) and anchor.is_inside_tree()
	var batch_fg: bool = director != null and not director.idle() and director._volleys.size() >= 4
	var batched: bool = not use_surface and not attach_ok and director != null and (director.batch_gas(p) or batch_fg)
	var local_p := Vector3.ZERO
	var local_axis := dir_n
	if attach_ok:
		var inv: Transform3D = anchor.global_transform.affine_inverse()
		local_p = inv * p
		local_axis = (inv.basis * dir_n).normalized()
	# issue 4171: a card draws no random number, books no flash and reads its age from `at`, so it can wait for a quiet frame
	fx.later_soft(at, func l_combat_vfx() -> void:
		if fx.now >= at + life:
			return
		if batched:
			var cb = _combat_batch(fx, asset_id)
			if cb != null:
				if blend_mode == "add":   # the batch is not lit smoke either, so fx._smoke_batches passes it by
					cb.node.material_override.set_shader_parameter("smoke_sun_dir", fx.smoke_sun_dir)
				cb.emit(p, at, life, size * fx.unit, px, power, dir_n, velocity, col, opacity, spin,
					1.0 if fx.reduce_flashing else 0.0)
				return
		var attached := attach_ok and is_instance_valid(anchor) and anchor.is_inside_tree() and anchor.is_visible_in_tree()
		if attach_ok and not attached:
			return
		var live_axis := (anchor.global_transform.basis * local_axis).normalized() if attached else dir_n
		var mi: MeshInstance3D = fx.picture("combat_vfx|" + asset_id, func() -> ShaderMaterial: return material(fx, asset_id), "fx_combat_" + asset_id)
		var gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0
		if attached:
			mi.global_position = anchor.global_transform * local_p
			_register_attached_follower(fx, mi, gen, anchor, local_p, local_axis, at + life + 0.02)
		elif use_surface:
			mi.mesh = surface_patch_mesh(fx)
			var live_frame := sframe
			if bool(sframe.get("has_target", false)) and surface_target != null and not surface_target.gone and is_instance_valid(surface_target.root):
				var xf: Transform3D = surface_target.xf()
				var wn: Vector3 = (xf.basis * (sframe["ln"] as Vector3)).normalized()
				var wt1: Vector3 = (xf.basis * (sframe["lt1"] as Vector3)).normalized()
				var wt2: Vector3 = wn.cross(wt1).normalized()
				wt1 = wt2.cross(wn).normalized()
				live_frame = sframe.duplicate()
				live_frame["normal"] = wn
				live_frame["basis"] = Basis(wt1, wt2, wn)
				live_frame["pos"] = xf * (sframe["lp"] as Vector3) + wn * 0.025
			mi.global_transform = Transform3D(live_frame["basis"], live_frame["pos"])
			mi.set_meta("shield_surface_aligned", true)
			mi.set_meta("shield_surface_normal", live_frame["normal"])
			mi.set_meta("shield_surface_pos", live_frame["pos"])
			register_surface_follower(fx, mi, surface_target, live_frame, at + life + 0.02)
		else:
			mi.global_position = p
		fx.later_soft(at + life + 0.02, fx.free_picture.bind(weakref(mi), gen))
		mi.set_meta("combat_vfx_asset", asset_id)
		mi.set_meta("combat_vfx_blend", blend_mode)
		mi.set_meta("fx_picture_kind", "combat_vfx")
		mi.extra_cull_margin = size * 2.5 + velocity.length() * life
		var m := mi.material_override as ShaderMaterial
		# combat_vfx|* is a self-reset pool bank: the 6 static spec uniforms stay bound from material().
		m.set_shader_parameter("born", at)
		m.set_shader_parameter("lifetime", life)
		var eff_size: float = size * fx.unit
		if use_surface and float(sframe.get("max_extent", 0.0)) > 0.001:
			eff_size = minf(eff_size, float(sframe["max_extent"]))
		m.set_shader_parameter("extent", eff_size)
		m.set_shader_parameter("min_pixels", px)
		m.set_shader_parameter("intensity", power)
		m.set_shader_parameter("opacity", opacity)
		m.set_shader_parameter("axis_world", live_axis)
		m.set_shader_parameter("velocity", velocity)
		m.set_shader_parameter("tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("spin", spin)
		m.set_shader_parameter("soft_flash", 1.0 if fx.reduce_flashing else 0.0)
		m.set_shader_parameter("calm_intensity", minf(power, 0.75))
		if blend_mode == "add":
			m.set_shader_parameter("smoke_sun_dir", fx.smoke_sun_dir)   # not lit smoke, so fx.lit_smoke never binds it
			m.set_shader_parameter("surface_mode", 1.0 if use_surface else 0.0)
			m.set_shader_parameter("dome_curve", sframe.get("curve", Vector2.ZERO) if use_surface else Vector2.ZERO)
			m.set_shader_parameter("max_extent", float(sframe.get("max_extent", 0.0)) if use_surface else 0.0)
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
	var scale: float = [0.0, 0.72, 0.94, 1.15][clampi(w, 1, 3)]
	var faction := String(src.faction) if src != null else ""
	var op := 0.78 if faction == "sunward" else 0.94
	var size := 1.85 * scale * k
	return draw(fx, "wpn_muzzle_flash_heavy", p + dir * 0.06 * k, dir, at + 0.008, size, 0.24, col, 1.35,
		dir * 1.0 * k * fx.unit, op, 14.0, null, true)


static func shield_break(fx, p: Vector3, n: Vector3, at: float, k: float, col: Color, size := 3.2, life := 0.56,
		target = null) -> bool:
	var dur := maxf(life, 0.48)
	var sz := clampf(maxf(size * 0.95, 2.4 * k), 2.2 * k, 5.2 * k)
	var power := 1.55 * (0.65 if fx.reduce_flashing else 1.0)
	return draw(fx, "shield_break_shatter", p, n, at, sz, dur, col, power,
		Vector3.ZERO, 0.96, 18.0, null, false, target, true)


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
