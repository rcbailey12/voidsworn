extends RefCounted
# Issue 4355 (Refs #4255), Visual Pilot B: the living hull exterior. Three things, all reused from maps the hull already has:
#   1. micro-roughness: the faction grain (render/look.gd _detail_layer) also moves the baked roughness, per faction;
#   2. a selective clearcoat: only smooth, open, painted faces carry it, never a rough, sooted or occluded one;
#   3. impact heat memory: a fresh wound's rim glows and cools over HEAT_LIFE (fx/fx_hull.gd damage shader).
#
# One GLSL text (SURFACE_GLSL) sits inside fx_hull.gd EXTERIOR, which draws the damaged hull AND, through wrap(), the intact
# one, so the first hit changes nothing on plating the shot did not touch. Every term is behind the uniform hull_pilot: a
# material without it (props, stations, VS_VISUAL_PILOT_B=0) keeps main's exact numbers.
#
# Never write TANGENT or BINORMAL here. Godot's own material swaps them for a triplanar frame that folds flat on a 45 degree
# bevel. With no anisotropy nothing shows. EXTERIOR writes ANISOTROPY only for a source that asks for it (fx_hull.gd _aniso_code,
# issue 4971); there the highlight divides by that frame, and hulls burst into white bloom on the RTX 5080. The mesh's own UV
# frame is the one the normal and bent normal maps were baked in.
#
# wrap() turns a fitted hull BaseMaterial3D into that ShaderMaterial at run time (no rebake). The wrapper keeps its source as
# "fx_hull_source", the same mark a damage surface uses, so every reader that unwraps a wound unwraps an intact hull too.
# Stateless: no GPU statics. The source holds only a weak reference to its wrapper, so the pair dies with the last ship.
# The GLSL stays inside what tools/ci/vertex_probe.gd can run, so the headless check evaluates the real shader text.

const BENT := preload("res://render/look_bent_normal.gd")
const FactionIds := preload("res://rules/faction_ids.gd")

const ENV_TOGGLE := "VS_VISUAL_PILOT_B"
const META_WRAPPED := "look_surface_wrapped"   # on the wrapper
const META_REF := "look_surface_ref"           # on the source: WeakRef to its wrapper
const META_STAMP := "look_surface_stamp"       # on the wrapper: what it was made from, written once
const META_FIT := "look_surface_fit"           # on the wrapper: its grain scale, the one thing a refit moves
const META_SSS_CACHE := "look_sss_mask_cache"  # on the source: [cache_key, resolved_path] for sss_mask_path()
const MICRO_KEY := "micro_lib"                 # glTF material extra: 1 opts this surface into the faction's micro-materials (issue 4396)
const LOOK_METAS := ["look_hull", "look_rim_soft", "look_rim_none"]   # read off the live material by render/look_rim.gd

# rough: pivot, contrast about it, grain swing, extra swing on bare metal. The swing is roughness per standard deviation of
# the grain, so it fades by itself as the grain averages out with distance (mip maps) and never shimmers.
# grain: the tile's linear mean and spread (measured on the shipped tiles), then a flat roughness shift.
# coat: strength, coat roughness. band: baked roughness where the coat is full and where it is gone, then the same for
# baked AO (gone, full). cut: the share of the coat lost on bare metal and in the grain's pits. authored_band: band for an authored
# hull (issue 4977). Painted pearl runs 0.35 to 0.46, past the old band's end; matte ribs and lead start at 0.71 and stay bare.
# The bands come from area-weighted samples of the shipped hulls: Glasswright facets sit at 0.14 to 0.39, all others wider.
const PROFILES := {
	"sunward": {"rough": [0.66, 1.10, 0.050, 0.055], "grain": [0.789, 0.160, 0.0]},   # brushed, forged iron
	"hullbreakers": {"rough": [0.72, 1.15, 0.075, 0.020], "grain": [0.802, 0.156, 0.020]},   # oil-stained scrap, matte ash
	"meridian": {"rough": [0.58, 1.15, 0.028, 0.015], "grain": [0.912, 0.091, 0.0],     # ceramic against enamel
		"coat": [0.28, 0.22], "band": [0.42, 0.58, 0.55, 0.88], "cut": [1.0, 0.35]},
	"glasswrights": {"rough": [0.29, 1.35, 0.030, 0.0], "grain": [0.980, 0.039, 0.0],          # glossy facets, matte ribs
		"coat": [0.26, 0.18], "band": [0.22, 0.32, 0.45, 0.80], "authored_band": [0.30, 0.50, 0.45, 0.80], "cut": [0.0, 0.40]},
	"chorus": {"rough": [0.55, 1.05, 0.040, 0.0], "grain": [0.767, 0.089, 0.010],       # dry chitin, a sheen on open ridges
		"coat": [0.09, 0.42], "band": [0.30, 0.48, 0.78, 0.98], "cut": [0.0, 0.70]},
	"eclipse": {"rough": [0.55, 1.22, 0.034, 0.025], "grain": [0.928, 0.078, 0.0],    # faceted obsidian
		"coat": [0.30, 0.20], "band": [0.44, 0.60, 0.50, 0.88], "cut": [0.60, 0.40]},
}
const ROUGH_MIN := 0.08
const ROUGH_MAX := 0.98

const SURFACE_GLSL := """
// Issue 4355 (render/look_hull_surface.gd): one text for the intact and the damaged hull. hull_pilot 0 leaves it all out.
uniform float hull_pilot = 0.0;
uniform vec4 hull_micro = vec4(0.5, 1.0, 0.0, 0.0);   // pivot, contrast, grain swing, extra swing on metal
uniform vec4 hull_grain = vec4(1.0, 0.0, 0.0, 0.0);   // grain mean, 1 / spread, roughness shift, AO floor to undo
uniform vec4 hull_coat_band = vec4(0.0, 1.0, 0.0, 1.0);   // roughness full, gone; AO gone, full
uniform vec2 hull_coat_cut = vec2(0.0, 0.0);   // coat lost on bare metal, in the grain's pits
float hull_grain_dev(vec3 grain) {
	return clamp(((grain.x + grain.y + grain.z) / 3.0 - hull_grain.x) * hull_grain.y, -2.0, 2.0);
}
float hull_micro_rough(float rough, float metal, float dev) {
	float base = hull_micro.x + (rough - hull_micro.x) * hull_micro.y + hull_grain.z;
	return clamp(base - dev * (hull_micro.z + hull_micro.w * metal), 0.08, 0.98);
}
float hull_coat_mask(float rough, float ao, float metal, float dev) {
	float open = clamp((ao - hull_grain.w) / max(1.0 - hull_grain.w, 0.001), 0.0, 1.0);
	float face = (1.0 - smoothstep(hull_coat_band.x, hull_coat_band.y, rough)) * smoothstep(hull_coat_band.z, hull_coat_band.w, open);
	return face * (1.0 - hull_coat_cut.x * smoothstep(0.35, 0.75, metal)) * (1.0 - hull_coat_cut.y * smoothstep(0.0, 1.5, -dev));
}
"""

# ------------------------------------------------------------------ impact heat memory

const HEAT_MAX := 8               # impacts a hull surface remembers at once (the shader's arrays)
const HEAT_LIFE := [6.0, 8.0]     # battle seconds to go cold: a light hit, a heavy one
const HEAT_AMBER := Color(1.0, 0.42, 0.10)   # hot iron, linear
const HEAT_TINT := 0.30           # how far the amber leans to the faction's own torn-edge colour

# scene_t is the battle clock (it stops with a pause) and fx_calm is Reduce flashing (it moves at once, paused or not), so
# the glow cools and obeys the option with no script work per frame.
const HEAT_UNIFORMS := """
global uniform float scene_t;
global uniform float fx_calm;
uniform int fx_impact_count = 0;
uniform float fx_impact_until = 0.0;   // every impact is cold from here on, and the loop is skipped
uniform vec4 fx_impact[8];   // hull point, reach
uniform vec4 fx_impact_at[8];   // struck at, seconds to cool, strength, 1 for an open cut (only its lip glows)
uniform vec3 fx_impact_col = vec3(1.0, 0.42, 0.10);
float fx_impact_temp(float age, float life) {
	if (age < -0.5 || age >= life) { return 0.0; }
	float u = max(age, 0.0) / max(life, 0.001);
	return exp(-2.4 * u) * (1.0 - smoothstep(0.72, 1.0, u));
}
vec3 fx_impact_glow(vec3 p, float lip) {
	float hot = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i < fx_impact_count) {
			vec3 q = (p - fx_impact[i].xyz) / max(fx_impact[i].w, 0.0001);
			float reach = length(q);
			if (reach < 1.25) {
				float temp = fx_impact_temp(scene_t - fx_impact_at[i].x, fx_impact_at[i].y);
				// Three slow waves break the edge up. Never a hash grid: it lit square patches (issue 3047).
				float wob = 0.08 * sin(q.x * 5.3 + q.y * 3.1 + q.z * 4.7) + 0.06 * sin(q.y * 9.1 - q.x * 4.3 + q.z * 6.7) + 0.03 * sin(q.z * 13.7 + q.x * 11.3);
				// Heat leaves the thin outer plating first, so the glow draws in to the wound as it dies.
				float near = 1.0 - smoothstep(0.25, 0.60 + 0.40 * temp, reach + wob);
				hot = max(hot, temp * fx_impact_at[i].z * near * mix(1.0, lip, fx_impact_at[i].w));
			}
		}
	}
	hot = mix(hot, min(hot, 0.42), clamp(fx_calm, 0.0, 1.0));
	vec3 ember = mix(fx_impact_col * vec3(0.42, 0.10, 0.05), fx_impact_col, smoothstep(0.12, 0.62, hot));
	return ember * hot * hot * 2.4;
}
"""

const HEAT_APPLY := """
// Issue 4355: the torn lip and the scorch collar of a fresh hit glow, then cool to the slag the soot already paints.
if (hull_pilot > 0.5 && fx_impact_count > 0 && scene_t < fx_impact_until) { EMISSION += fx_impact_glow(fx_hull_p, max(fx_soot, fx_lip)); }
"""


# ------------------------------------------------------------------ Stage 1 living surfaces (issue 4843, off by default)
# VS_STAGE1_LIGHT=1 (render/look.gd STAGE1) gives two factions a surface of their own. fx/fx_hull.gd _stage_code() lays the text into
# EXTERIOR, so the intact hull and the wounded one wear the same skin. The bands come from area samples of B16_23, I15_11 and I16_11.
#   chorus        a quarter of the hull bakes AO under 0.24: those folds take a wet coat, the open ridges go dry and chalky, and thin
#                 edges let warm light through (scatter, backlight and a faint glow that the ship's power puts out)
#   glasswrights  the smoked glass bakes no metal and the pearl ribs 0.65, so metal tells them apart. Under the glass lies a second
#                 layer of cut stones, read where the bent view ray lands, so it slides as the camera moves. Always opaque: it never
#                 writes ALPHA or reads the screen, so no beam or shield can sort wrongly against it. The rainbow is a tinted
#                 mirror at grazing view, not a glow, so a dead hull keeps none.
# Each entry: declarations, lines after BACKLIGHT, lines after EMISSION. Every name starts with stage_, because the damage text shares
# their scope. Tuning values, to be judged on the PC (RULEBOOK 0.4).
const ENV_STAGE1 := "VS_STAGE1_LIGHT"
const ENV_RIM_FLOOR := "VS_HULL_RIM_FLOOR"
# Issue 5370: opt-in A/B grazing-angle rim contrast floor (default OFF until Ryan approves cam26/60/170 pictures).
# Strictly limited to dark-on-dark Eclipse and Ashfall Hullbreakers hulls: [rim_floor, rim_tint_floor].
const RIM_FLOOR := {
	"eclipse": [0.28, 0.35],
	"hullbreakers": [0.22, 0.30],
}

# Issue 5370: standalone Forward+ masked PBR-SSS for Chorus and Glasswrights ONLY, decoupled from VS_STAGE1_LIGHT.
# Hard-surface factions (sunward, meridian, hullbreakers, eclipse), dead wrecks and missing masks emit zero SSS_STRENGTH.
const SSS_FACTIONS := ["chorus", "glasswrights"]
const SSS_UNIFORM := "uniform sampler2D sss_mask : hint_default_black, filter_linear_mipmap_anisotropic;\n"
const SSS_GLSL := {
	"chorus": """
	float sss_power = clamp(fx_power, 0.0, 1.0);
	float chitin_weight = texture(sss_mask, UV).r * sss_power;
	float chitin_glance = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.5);
	SSS_STRENGTH = chitin_weight * (0.095 + 0.105 * chitin_glance);
	BACKLIGHT = BACKLIGHT * sss_power + vec3(1.0, 0.43, 0.18) * chitin_weight * (0.055 + 0.14 * chitin_glance);
""",
	"glasswrights": """
	float sss_power = clamp(fx_power, 0.0, 1.0);
	float pearl_weight = texture(sss_mask, UV).r * sss_power;
	float pearl_glance = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.2);
	SSS_STRENGTH = pearl_weight * (0.08 + 0.09 * pearl_glance);
	BACKLIGHT = BACKLIGHT * sss_power + vec3(0.76, 0.90, 1.0) * pearl_weight * (0.035 + 0.08 * pearl_glance);
""",
}
const STAGE_OPEN := """
float stage_open(float ao) { return clamp((ao - hull_grain.w) / max(1.0 - hull_grain.w, 0.001), 0.0, 1.0); }   // the baked AO, 0 to 1
"""
const STAGE := {
	"chorus": [STAGE_OPEN + """
uniform vec3 stage_warm : source_color = vec3(1.0, 0.62, 0.42);
""", """
	float stage_wet = 1.0 - smoothstep(0.15, 0.55, stage_open(AO));
	float stage_thin = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.5) * smoothstep(0.35, 0.80, stage_open(AO));
	ROUGHNESS = mix(ROUGHNESS, 0.85, 0.92 * (1.0 - stage_wet));
	CLEARCOAT = 0.9 * stage_wet;
	CLEARCOAT_ROUGHNESS = mix(0.85, 0.10, stage_wet);
	SSS_STRENGTH = 0.35 + 0.45 * stage_thin;
	BACKLIGHT += stage_warm * 0.5 * stage_thin;
""", "\tEMISSION += stage_warm * 0.06 * stage_thin;\n"],
	"glasswrights": [STAGE_OPEN + """
uniform vec2 stage_cut = vec2(4.0, 0.06);   // inner facets a grain tile, and how deep they lie in tiles (one tile is 4 game units)
// Three skewed waves fold space into flat stones. xyz: the way this one faces, w: 0 on a cut line, 1 in the middle.
vec4 stage_stone(vec3 p) {
	vec3 u = vec3(0.83, 0.34, -0.44);
	vec3 v = vec3(-0.29, 0.88, 0.38);
	vec3 w = vec3(0.47, -0.33, 0.82);
	vec3 q = vec3(dot(p, u), dot(p, v), dot(p, w));
	q += abs(fract(q.yzx * 0.43 + vec3(0.2)) - vec3(0.5)) * 0.7;   // uneven sizes, still flat
	vec3 f = fract(q) - vec3(0.5);
	vec3 side = step(vec3(0.0), f) * 2.0 - vec3(1.0);
	vec3 line = min(abs(f), vec3(0.5) - abs(f));
	return vec4(normalize(u * side.x + v * side.y + w * side.z), 4.0 * min(line.x, min(line.y, line.z)));
}
""", """
	float stage_face = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float stage_rim = pow(max(1.0 - stage_face, 0.0), 2.5);
	float stage_skin = (1.0 - smoothstep(0.26, 0.40, ROUGHNESS)) * smoothstep(0.40, 0.75, stage_open(AO));
	float stage_glass = stage_skin * (1.0 - smoothstep(0.10, 0.30, METALLIC));
	// The view ray bends into the glass in tangent space, then runs one depth down and so far sideways.
	vec3 stage_ray = refract(-normalize(vec3(dot(VIEW, TANGENT), dot(VIEW, BINORMAL), max(stage_face, 0.05))), vec3(0.0, 0.0, 1.0), 0.66);
	stage_ray = stage_ray / -stage_ray.z;
	vec3 stage_way = (hull_tp_t * stage_ray.x + hull_tp_b * stage_ray.y + hull_tp_n * stage_ray.z) * vec3(1.0, -1.0, 1.0);
	vec4 stage_gem = stage_stone((hull_tp_pos + stage_way * stage_cut.y) * stage_cut.x);
	// Stones near a pixel wide fade to their mean, so a far hull never shimmers.
	float stage_step = length(vec2(length(dFdx(hull_tp_pos)), length(dFdy(hull_tp_pos))));
	float stage_far = clamp(stage_step * stage_cut.x * 2.0, 0.0, 1.0);
	float stage_glint = mix(pow(abs(dot(stage_gem.xyz, normalize(stage_way + vec3(1e-5)))), 3.0), 0.25, stage_far);
	// The pane's dye is baked in the glow map. It is read below the skin too, and used as paint, never as light.
	float stage_texel = length(vec2(length(dFdx(UV)), length(dFdy(UV)))) / max(stage_step, 1e-6);
	vec2 stage_slide = clamp(vec2(stage_ray.x, -stage_ray.y) * stage_cut.y * stage_texel, vec2(-0.02), vec2(0.02));
	vec3 stage_jewel = (ALBEDO + texture(hull_emission, UV + stage_slide).rgb * 0.6) * (0.35 + 2.2 * stage_glint);
	vec3 stage_deep = mix(ALBEDO * vec3(0.30, 0.38, 0.44), stage_jewel, mix(smoothstep(0.0, 0.18, stage_gem.w), 0.9, stage_far));
	ALBEDO = mix(ALBEDO, min(stage_deep, vec3(0.9)), stage_glass * 0.85 * (1.0 - stage_rim));
	vec3 stage_film = vec3(0.5) + cos((vec3(0.0, 0.33, 0.67) + vec3(2.5 * stage_face + 0.3 * stage_glint)) * 6.2831853) * 0.5;
	ALBEDO = mix(ALBEDO, stage_film, 0.55 * stage_skin * stage_rim);
	METALLIC = mix(METALLIC, 0.9, 0.55 * stage_skin * stage_rim);
	// Two highlights: a wide one the stones bend, and a sharp one from the thin coat on the skin.
	ROUGHNESS = max(ROUGHNESS, 0.20 * stage_glass);
	NORMAL_MAP += vec3(dot(stage_gem.xyz, hull_tp_t), dot(stage_gem.xyz, hull_tp_b), 0.0) * 0.06 * stage_glass * (1.0 - stage_far);
	CLEARCOAT = max(CLEARCOAT, 0.85 * stage_skin);
	CLEARCOAT_ROUGHNESS = 0.05;
""", ""],
}


static func stage1() -> bool:
	return OS.get_environment(ENV_STAGE1) == "1"


static func rim_floor_enabled() -> bool:
	return OS.get_environment(ENV_RIM_FLOOR) == "1"


# Issue 5370: opt-in [rim_floor, rim_tint_floor] strictly for live Eclipse and Hullbreakers surfaces, else [].
static func rim_floor_for(mat: Material) -> Array:
	if not rim_floor_enabled() or mat == null or mat.has_meta("dead_wreck") or not mat.has_meta("look_hull"):
		return []
	if bool(mat.get_meta("fx_authored_interior", false)) or bool(mat.get_meta("fx_open_bay_trim", false)):
		return []
	var fac := FactionIds.canon(mat.get_meta("look_hull", ""))
	return RIM_FLOOR.get(fac, [])


# Issue 5370: canonical SSS-eligible faction ("chorus" or "glasswrights") for an opaque live exterior material, else "".
static func sss_faction(mat: Material) -> String:
	var m := mat as BaseMaterial3D
	if m == null or m.has_meta("dead_wreck") or not m.has_meta("look_hull") or m.albedo_texture == null:
		return ""
	if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return ""
	if bool(m.get_meta("fx_authored_interior", false)) or bool(m.get_meta("fx_open_bay_trim", false)):
		return ""
	var fac := FactionIds.canon(m.get_meta("look_hull", ""))
	return fac if fac in SSS_FACTIONS else ""


# Ordered companion SSS mask candidates for a Chorus or Glasswrights material, or empty for hard-surface/ineligible materials.
static func sss_mask_candidates(mat: Material) -> Array[String]:
	var out: Array[String] = []
	var fac: String = sss_faction(mat)
	if fac.is_empty():
		return out
	var m := mat as BaseMaterial3D
	var path: String = m.albedo_texture.resource_path.strip_edges()
	if path.is_empty() or path.contains("::") or path.begins_with("user://"):
		return out
	if path.begins_with(BENT.POOLED_TEX_PREFIX):
		var code: String = BENT.infer_code_from_material(m.resource_name)
		var role: String = BENT.classify_material_role(m.resource_name, code)
		if code.is_empty() or not (role in ["hull", "parts"]):
			return out
		var raw_tails: Array = (["_parts_thin.png"] if role == "parts" else ["_hull_thin.png", "_thin.png"]) if fac == "chorus" \
			else (["_parts_sss.png", "_parts_thin.png"] if role == "parts" else ["_hull_sss.png", "_hull_thin.png"])
		var raw_roots: Array = ["res://assets/ships/%s" % code, "res://gen/ships/%s" % code]
		for root_item in raw_roots:
			var root_dir: String = str(root_item)
			for tail_item in raw_tails:
				var cand: String = root_dir.path_join(code + str(tail_item))
				if not out.has(cand):
					out.append(cand)
		return out
	var file: String = path.get_file()
	var dir: String = path.get_base_dir()
	if file.ends_with("_parts_base.png"):
		var stem: String = file.trim_suffix("_parts_base.png")
		if fac == "chorus":
			out.append(dir.path_join(stem + "_parts_thin.png"))
		else:
			out.append(dir.path_join(stem + "_parts_sss.png"))
			out.append(dir.path_join(stem + "_parts_thin.png"))
	elif file.ends_with("_base.png"):
		var stem: String = file.trim_suffix("_base.png")
		if fac == "chorus":
			out.append(dir.path_join(stem + "_hull_thin.png"))
			out.append(dir.path_join(stem + "_thin.png"))
		else:
			out.append(dir.path_join(stem + "_hull_sss.png"))
			out.append(dir.path_join(stem + "_hull_thin.png"))
	return out


static func _sss_path_exists(path: String) -> bool:
	var trimmed: String = path.strip_edges()
	if trimmed.is_empty() or trimmed.contains("::") or trimmed.begins_with("user://"):
		return false
	if trimmed.begins_with("res://"):
		return ResourceLoader.exists(trimmed, "Texture2D")
	return FileAccess.file_exists(trimmed)


# First existing companion SSS mask path for `mat`, or "" when absent or ineligible.
# Cached on the source material keyed by (faction, albedo_path, resource_name) so _stamp() avoids repeated I/O
# while still invalidating immediately if look_hull, albedo_texture or resource_name changes.
static func sss_mask_path(mat: Material) -> String:
	var fac: String = sss_faction(mat)
	if fac.is_empty():
		return ""
	var m := mat as BaseMaterial3D
	var tex_path: String = m.albedo_texture.resource_path.strip_edges()
	if tex_path.is_empty() or tex_path.contains("::") or tex_path.begins_with("user://"):
		return ""
	var cache_key: String = "%s|%s|%s" % [fac, tex_path, m.resource_name]
	if m.has_meta(META_SSS_CACHE):
		var cached: Variant = m.get_meta(META_SSS_CACHE)
		if cached is Array and (cached as Array).size() == 2 and str((cached as Array)[0]) == cache_key:
			return str((cached as Array)[1])
	var resolved: String = ""
	for cand: String in sss_mask_candidates(m):
		if _sss_path_exists(cand):
			resolved = cand
			break
	m.set_meta(META_SSS_CACHE, [cache_key, resolved])
	return resolved


# PCK-safe optional Texture2D load for a resolved SSS mask path; never throws on missing or unimported assets.
static func load_sss_mask(path: String) -> Texture2D:
	var trimmed: String = path.strip_edges()
	if trimmed.is_empty() or trimmed.contains("::") or trimmed.begins_with("user://"):
		return null
	if trimmed.begins_with("res://"):
		if not ResourceLoader.exists(trimmed, "Texture2D"):
			return null
		return ResourceLoader.load(trimmed, "Texture2D") as Texture2D
	if not FileAccess.file_exists(trimmed):
		return null
	var img: Image = Image.load_from_file(trimmed)
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


static func enabled() -> bool:
	return OS.get_environment(ENV_TOGGLE) != "0"


static func is_wrapped(mat: Material) -> bool:
	return mat != null and mat.has_meta(META_WRAPPED)


# The paint under a wrapper or a damage surface; any other material is its own source.
static func source_of(mat: Material) -> Material:
	return mat.get_meta("fx_hull_source", mat) as Material if mat != null else null


# True for an opaque, painted hull or parts surface that LOOK.hull() has laid its grain on, and that EXTERIOR draws in full.
# Glow fittings, windows, open bays, rooms, joints, glass and anything with a feature EXTERIOR lacks stay as they are.
static func qualifies(mat: Material) -> bool:
	var m := mat as BaseMaterial3D
	if m == null or not m.has_meta("look_hull") or not m.has_meta("look_detail"):
		return false
	if BENT.classify_material_role(m.resource_name).is_empty() or not PROFILES.has(FactionIds.canon(m.get_meta("look_hull", ""))):
		return false
	for mark in ["fx_open_bay_trim", "fx_authored_interior"]:
		if m.has_meta(mark) and bool(m.get_meta(mark)):
			return false
	if _extras(m).has("ps_glow"):
		return false
	if not m.detail_enabled or not m.uv2_triplanar or m.uv2_world_triplanar or m.detail_albedo == null or m.detail_normal == null \
			or m.detail_mask != null or m.detail_blend_mode != BaseMaterial3D.BLEND_MODE_MUL:
		return false
	if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or m.blend_mode != BaseMaterial3D.BLEND_MODE_MIX \
			or m.cull_mode != BaseMaterial3D.CULL_DISABLED or m.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL \
			or m.stencil_mode != BaseMaterial3D.STENCIL_MODE_DISABLED or m.next_pass != null:
		return false
	return not (m.refraction_enabled or m.subsurf_scatter_enabled or m.heightmap_enabled or m.uv1_triplanar or m.grow
		or m.no_depth_test or m.proximity_fade_enabled or m.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED)


static func _extras(m: Material) -> Dictionary:
	var extras = m.get_meta("extras", {})
	return extras if extras is Dictionary else {}


# Issue 4396 (Refs #4366): true for a hull surface that wears the faction's micro-materials, one tile per material slot, in place of
# the single grain. Only a glb that says micro_lib: 1 opts in, so every hull installed before it draws exactly as it did. When the
# baked arrays are missing, LOOK.micro_arrays() says so once and the hull keeps its grain.
static func is_hybrid(mat: Material) -> bool:
	return qualifies(mat) and _opts_in(mat) and not _micro(mat).is_empty()


static func _opts_in(m: Material) -> bool:
	var v = _extras(m).get(MICRO_KEY, 0)
	return (v is float or v is int) and v == 1


# By path, not preload: look.gd preloads this file.
static func _micro(m: Material) -> Array:
	return load("res://render/look.gd").micro_arrays(FactionIds.canon(m.get_meta("look_hull", "")))


# The uniforms that turn EXTERIOR's hybrid branch on, or {} for every other surface. LOOK._detail_layer() raised the normal scale to
# outweigh the grain normal it mixes in; the hybrid branch mixes nothing in, so the baked relief takes its own depth back.
static func hybrid_params(mat: Material) -> Dictionary:
	if not is_hybrid(mat):
		return {}
	var m := mat as BaseMaterial3D
	var maps := _micro(m)
	var grain: Array = load("res://render/look.gd").detail_maps(m.get_meta("look_detail", ""))
	var share := float(grain[2]) if not grain.is_empty() else 0.0
	return {"hull_hybrid": true, "micro_a": maps[0], "micro_n": maps[1], "hull_normal_scale": m.normal_scale * maxf(1.0 - share, 0.2)}


# The hull_* uniforms fx_hull.gd _exterior() adds for this source, or {} when the pilot is off or the surface is not a hull.
# An authored coat in the glTF extras wins over the faction's: 0 means no coat at all (issues 1423 and 3104). A faction whose
# own coat is 0 (Sunward, Hullbreakers) is bare metal and stays so whatever the file says.
# A hybrid hull's micro-materials carry their own roughness, so its baked roughness passes through untouched: contrast 1, no grain
# swing, no shift. It keeps its coat and its impact heat.
static func params(mat: Material, grain_mean := -1.0) -> Dictionary:
	if not enabled() or not qualifies(mat):
		return {}
	var m := mat as BaseMaterial3D
	var p: Dictionary = PROFILES[FactionIds.canon(m.get_meta("look_hull", ""))]
	var rough: Array = p["rough"]
	var grain: Array = p["grain"]
	var coat: Array = p.get("coat", [0.0, 0.3])
	var coat_k: float = coat[0]
	var coat_rough: float = coat[1]
	var band: Array = p.get("band", [0.0, 1.0, 0.0, 1.0])
	var cut: Array = p.get("cut", [0.0, 0.0])
	var extras := _extras(m)
	if extras.get("authored_look", 0) == 1:
		band = p.get("authored_band", band)
	var strength := clampf(float(extras.get("coat", coat_k)), 0.0, 1.0) if coat_k > 0.0 else 0.0
	var floor_ao := float(m.get_meta("look_ao_floor", 0.0)) if m.ao_enabled and not m is ORMMaterial3D else 0.0
	var hybrid := is_hybrid(m)
	return {
		"hull_pilot": 1.0,
		"hull_micro": Vector4(0.5, 1.0, 0.0, 0.0) if hybrid else Vector4(rough[0], rough[1], rough[2], rough[3]),
		"hull_grain": Vector4(1.0, 0.0, 0.0, floor_ao) if hybrid
			else Vector4(grain_mean if grain_mean > 0.0 else float(grain[0]), 1.0 / float(grain[1]), grain[2], floor_ao),
		"hull_coat_band": Vector4(band[0], band[1], band[2], band[3]),
		"hull_coat_cut": Vector2(cut[0], cut[1]),
		"hull_coat": strength,
		"hull_coat_rough": float(extras.get("coat_rough", coat_rough)),
	}


# The intact hull's ShaderMaterial for a fitted source, shared by every surface and ship that wears that source. Returns the
# material it was given when there is nothing to do. Main thread only (ShipView.setup_end). A hybrid hull is wrapped with the pilot
# off too: Godot's own material cannot read the micro-materials.
static func wrap(mat: Material) -> Material:
	if is_wrapped(mat) or not qualifies(mat) or not (enabled() or is_hybrid(mat)):
		return mat
	var src := mat as BaseMaterial3D
	var stamp := _stamp(src)
	var ref: WeakRef = src.get_meta(META_REF) if src.has_meta(META_REF) else null
	var kept: ShaderMaterial = ref.get_ref() as ShaderMaterial if ref != null else null
	# A copied material carries its original's reference along, so the wrapper must also name this very source.
	if kept != null and source_of(kept) == src and kept.get_meta(META_STAMP, 0) == stamp and kept.get_meta(META_FIT, Vector3.ZERO) == src.uv2_scale:
		return kept
	# By path, not preload: fx_hull.gd preloads look.gd, which preloads this file.
	var made: ShaderMaterial = load("res://fx/fx_hull.gd").intact_material(src)
	made.resource_name = src.resource_name
	made.render_priority = src.render_priority
	made.set_meta("fx_hull_source", src)
	made.set_meta(META_WRAPPED, true)
	made.set_meta(META_STAMP, stamp)
	made.set_meta(META_FIT, src.uv2_scale)
	for meta in LOOK_METAS:
		if src.has_meta(meta):
			made.set_meta(meta, src.get_meta(meta))
	src.set_meta(META_REF, weakref(made))
	return made


# LOOK.detail_fit() moved the source's grain: the wrapper follows, so the next wrap() reuses it. Its stamp stays as it was made:
# the source may have changed in other ways since, and a refit brings none of those along.
static func refit(worn: Material, src: BaseMaterial3D) -> void:
	(worn as ShaderMaterial).set_shader_parameter("hull_detail_scale", src.uv2_scale)
	worn.set_meta(META_FIT, src.uv2_scale)


# What may change on a source after it was wrapped, all but the fit (META_FIT): the bent normal map, the light, the authored coat,
# the switches and values of rim, anisotropy, backlight and clearcoat (issue 4977), and the micro-materials (issue 4396: the
# opt-in, and which arrays it was bound to). Also the pilot itself: a hybrid hull is wrapped with it on or off, and the two are
# not the same material.
static func _stamp(m: BaseMaterial3D) -> int:
	var micro := _micro(m) if _opts_in(m) else []
	return hash([enabled(), stage1(), rim_floor_enabled(), sss_mask_path(m), m.normal_scale, m.roughness, m.metallic, m.metallic_specular, m.rim, m.ao_light_affect,
		m.albedo_color, m.emission_enabled, m.emission_energy_multiplier, m.emission,
		m.rim_enabled, m.rim_tint, m.anisotropy_enabled, m.anisotropy, m.backlight_enabled, m.backlight,
		m.clearcoat_enabled, m.clearcoat, m.clearcoat_roughness, _extras(m).get("authored_look", 0) == 1,
		m.bent_normal_texture.get_instance_id() if m.bent_normal_enabled and m.bent_normal_texture != null else 0,
		m.get_meta("look_ao_floor", 0.0), _extras(m).get("coat"), _extras(m).get("coat_rough"),
		_extras(m).get(MICRO_KEY), micro.map(func(t: Texture2DArray) -> int: return t.get_instance_id())])


# The glow's hot colour for a faction look (fx/faction_look.gd of()): amber leaning to its torn-edge colour in death.
static func heat_colour(look: Dictionary) -> Color:
	var own = (look.get("death", {}) as Dictionary).get("rim")
	if own is Array and (own as Array).size() >= 3:
		own = Color(own[0], own[1], own[2])
	if not own is Color:
		own = look.get("damage_glow")
	return HEAT_AMBER.lerp(own, HEAT_TINT) if own is Color else HEAT_AMBER


static func heat_life(weight: int) -> float:
	return lerpf(HEAT_LIFE[0], HEAT_LIFE[1], clampf((weight - 1) / 3.0, 0.0, 1.0))
