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
# bevel. It has no anisotropy, so nothing shows; EXTERIOR writes ANISOTROPY, whose highlight divides by that frame, and the
# hulls burst into white bloom on the RTX 5080. The mesh's own UV frame is the one the normal and bent normal maps were baked in.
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
const MICRO_KEY := "micro_lib"                 # glTF material extra: 1 opts this surface into the faction's micro-materials (issue 4396)
const LOOK_METAS := ["look_hull", "look_rim_soft", "look_rim_none"]   # read off the live material by render/look_rim.gd

# rough: pivot, contrast about it, grain swing, extra swing on bare metal. The swing is roughness per standard deviation of
# the grain, so it fades by itself as the grain averages out with distance (mip maps) and never shimmers.
# grain: the tile's linear mean and spread (measured on the shipped tiles), then a flat roughness shift.
# coat: strength, coat roughness. band: baked roughness where the coat is full and where it is gone, then the same for
# baked AO (gone, full). cut: the share of the coat lost on bare metal and in the grain's pits.
# The bands come from area-weighted samples of the shipped hulls: Glasswright facets sit at 0.14 to 0.39, all others wider.
const PROFILES := {
	"sunward": {"rough": [0.66, 1.10, 0.050, 0.055], "grain": [0.789, 0.160, 0.0]},   # brushed, forged iron
	"hullbreakers": {"rough": [0.72, 1.15, 0.075, 0.020], "grain": [0.802, 0.156, 0.020]},   # oil-stained scrap, matte ash
	"meridian": {"rough": [0.58, 1.15, 0.028, 0.015], "grain": [0.912, 0.091, 0.0],     # ceramic against enamel
		"coat": [0.28, 0.22], "band": [0.42, 0.58, 0.55, 0.88], "cut": [1.0, 0.35]},
	"glasswrights": {"rough": [0.29, 1.35, 0.030, 0.0], "grain": [0.980, 0.039, 0.0],          # glossy facets, matte ribs
		"coat": [0.26, 0.18], "band": [0.22, 0.32, 0.45, 0.80], "cut": [0.0, 0.40]},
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


# What may change on a source after it was wrapped, all but the fit (META_FIT): the bent normal map, the light, the authored coat
# and the micro-materials (issue 4396: the opt-in, and which arrays it was bound to). Also the pilot itself: a hybrid hull is
# wrapped with it on or off, and the two are not the same material.
static func _stamp(m: BaseMaterial3D) -> int:
	var micro := _micro(m) if _opts_in(m) else []
	return hash([enabled(), m.normal_scale, m.roughness, m.metallic, m.metallic_specular, m.rim, m.ao_light_affect,
		m.albedo_color, m.emission_enabled, m.emission_energy_multiplier, m.emission,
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
