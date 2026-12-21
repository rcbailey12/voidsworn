extends RefCounted
# Ship deaths, drifting wrecks and the physics behind them, plus the shared hull decorations (scorch decals, breach
# holes, bent plates, venting plumes, debris bodies). Static functions; the state lives in fx.dstate.
#
# Four death beats: power loss, directional vent, staged cuts, drift and cooling.
# Mantaflow flipbooks replace fire volumes. Small hulls spin with a short hot trail before their pop; wings leave only a spark and puff.
# Triangle buckets and recessed boundary caps are prepared on a worker before death;
# the wrecks drift, tumble and cool. No worker wait blocks a death frame.

const SH := preload("res://fx/fx_shaders.gd")
const LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419 layer-split switch, off by default
const POOLS := preload("res://fx/fx_pool.gd")
const HULL := preload("res://fx/fx_hull.gd")
const HT := preload("res://render/hull_table.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const WOUNDS := preload("res://fx/fx_wounds_flag.gd")
const FLOOK_W := preload("res://fx/faction_look.gd")
const DAMAGE_PLUME := preload("res://fx/fx_damage_plume.gd")
const WEAPON_WEIGHT := preload("res://fx/weapon_weight.gd")
const FX_LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419
const DEBRIS := preload("res://fx/layers/debris.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")   # issue 1586: cause, faction, archetype and afterlife beats
const LABELS := preload("res://fx/fx_destruct_labels.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")   # issue 3080: the dense hulls' stand-in
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const CUT_CACHE := preload("res://fx/fx_death_cut_cache.gd")   # issue 3990: pristine cover cuts kept on disk between launches
const BREAKUP := preload("res://fx/breakup_profile.gd")   # issue 4135: how each faction's hull comes apart, as data
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: cut keys hash the faction stem
const STAGE_IN := preload("res://render/stage_in.gd")
const RENDER_LOOK := preload("res://render/look.gd")

const HULL_LAYER := 1
const DEBRIS_LAYER := 2
const HULL_GROUP := &"fx_hull_collider"   # the live hull colliders (add_collider); fx._gate_physics watches them (issue 1466)
const DEBRIS_CAP := 360
# Issue 1237 (Neon F7.1): a debris plate flies as before for DEBRIS_FREE_S, then takes DEBRIS_SETTLE_DAMP and slows to a
# stop, and Jolt puts it to sleep; anything still moving at DEBRIS_REST_S is stopped and put to sleep there. A sleeping
# plate stays where it came to rest and costs Jolt nothing until a hull knocks it. Plates no longer test each other
# (hull and wreck contacts only), and a wreck section leaves Jolt WRECK_PHYS_S after its release: it keeps its drift and turn
# on the effect clock, the way the kinematic tiers already drift. Seconds are effect-clock seconds.
const DEBRIS_FREE_S := 2.0
const DEBRIS_SETTLE_DAMP := 1.4
const DEBRIS_SETTLE_ADAMP := 1.2
const DEBRIS_REST_S := 5.5
const WRECK_PHYS_S := 4.0
const DEBRIS_WOKEN_S := 1.5   # a plate a wreck section knocks awake is at rest again this long after
const DEBRIS_VARIANTS := 4
const WRECK_COOL := 14.0
const HULK_VENT_TICK := 0.1
const SPLIT_GAS_MOUNT := ^"SplitGasMount"
const SPLIT_GAS_MAX_LIFE := 1.62
const SPLIT_GAS_FADE_S := 0.46
# How a torn edge cools lives in breakup_profile.gd (issue 4135: seam_heat, its hold and tail), counted in effect-clock
# seconds from each section's release, not from the killing blow.
const HEAT_STEP := 1.0 / 64.0   # a smaller change in heat is not sent to the material: nobody sees it, the renderer pays
const CAP_METAL := 0
const CAP_GLASS := 1
const CAP_FLESH := 2
const CAP_LIP := Color(0.25, 1.0, 0, 1)
const CAP_LIP_INSET := Color(0.25, 0.30, 0, 1)
const CAP_RIB := Color(0.45, 0, 0, 1)
const CAP_DECK := Color(0.60, 0, 0, 1)
const CAP_WALL := Color(0.75, 0, 0, 1)
const CAP_MACHINERY := Color(0.82, 0, 0, 1)
const CAP_CORE := Color(0.86, 0, 0, 1)

# Issue 462 (docs/playbooks/deaths_and_hits.md, "A death in three beats"): times are seconds from the killing blow.
# A cruiser: the tell to 1.38 (lights die, engines flare and go black, a tear opens from the hit side with three chain
# blasts walking along it), the break at 1.38, the core flash 0.28 later at the torn face, then ten secondaries on the
# two halves and cooling faces. A capital: the tell to 2.0 with five chain blasts and a shudder, three pieces, a bigger
# core, ten secondaries and 14 s of coals. Small hulls pop at 0.72 s and cool one chunk for six seconds (issue 463).
class DeathTimeline:
	var vent: float
	var cut: float
	var end: float
	var cuts: int
	var spacing: float
	var beats: Array
	var tier := ""
	var chain: Array = []     # chain blast times along the tear
	var tear_open := 0.3
	var tear_full := 0.0
	var core_delay := 0.0     # the core flash, after the break
	var secondaries := 0
	var sec_from := 0.0       # the secondaries' window, after the break
	var sec_to := 0.0
	var cool := 14.0          # how long the scorch on the outer plating takes to go dark
	func _init(big: bool, cut_count: int, tier_name := "", cause := "blast", organic := false, split_on_core := false) -> void:
		tier = tier_name
		cuts = cut_count if big else 1
		if not big:
			vent = 0.0
			cut = 0.72
			end = 0.96
			cool = 6.0
			spacing = 0.0
		elif tier == "capital":
			vent = 0.46
			cut = 2.0
			chain = [0.5, 0.85, 1.2, 1.55, 1.9]
			spacing = 0.30
			core_delay = 0.28
			secondaries = 10
			sec_from = 0.75
			sec_to = 4.2
			cool = 14.0
		else:
			vent = 0.46
			cut = 1.38
			chain = [0.5, 0.8, 1.1]
			spacing = 0.0
			core_delay = 0.28
			secondaries = 10
			sec_from = 0.72
			sec_to = 3.52
			cool = 8.6
		if big:
			end = cut + 0.67
			if split_on_core:
				# Ryan, Dec 4 2026: the Sunward explodes as it breaks. The split keeps its class time and the core
				# fires on the split itself, instead of the split waiting for the old core cue 0.28 s later.
				core_delay = 0.0
			# A lance cut: the tear is the beam's straight line, drawn fast; its outer scorch lasts longest.
			tear_full = 0.62 if cause == "cut" else cut - 0.05
			if cause == "cut": cool *= 1.4
		beats = [{"name": "power_loss", "at": 0.0}, {"name": "vent", "at": vent}]
		for t in chain: beats.append({"name": "chain_blast", "at": t})
		beats.append({"name": "structural_break", "at": cut})
		if big:
			beats.append({"name": "core_flash", "at": cut + core_delay})
			beats.append({"name": "secondaries", "at": cut + sec_from})
		beats.append({"name": "drift_and_cool", "at": cut + (sec_from if big else 0.3)})
		if big and organic:
			# Issue 1238 (F5.1): a big Chorus hull keeps its class's length of death (cruiser 1.38 s, capital 2.0 s to the
			# rupture) but none of the metal beats: no vent, no chain blasts along a tear, no core fireball, no secondaries.
			# The slow-motion beat lands just after the skin bursts.
			chain = []
			secondaries = 0
			core_delay = 0.1
			beats = [{"name": "power_loss", "at": 0.0}, {"name": "rupture", "at": cut}, {"name": "core_flash", "at": cut + core_delay},
				{"name": "drift_and_cool", "at": cut + 0.6}]

const ATLAS_DIR := "res://fx/atlases/death/"
# One pixel at the staging camera (r 170, vertical FOV 45, 1080 lines). The floor holds distant events readable;
# the world extent lets them grow naturally as the player zooms in.
const STAGING_UNITS_PER_PIXEL := 2.0 * 170.0 * tan(PI / 8.0) / 1080.0
# The one scale table's death core flash (issue 710, R247; docs/playbooks/scale.md), pixels at the staging camera.
const CORE_FLASH_PX := {"small": 216.0, "destroyer": 255.0, "cruiser": 185.0, "capital": 423.0}
# Minimum core card scale on a 1080-line view. The card floor is after the
# atlas calibration, so that divisor cannot shrink the far shot below the intended read.
const CORE_READ_PX := {"small": 112.0, "destroyer": 135.0, "cruiser": 104.0, "capital": 330.0}
const REACTOR_FLASH_SCALE := 0.42   # R466: keep the capital's hot card small

# Issue 354: where the visible gas starts inside the baked vent picture. Measured on today's pictures
# (godot/fx/atlases/death/{small,cruiser,capital}/vent_color.png): in frame 0 the gas runs down to row 0.90 of the crop,
# and the crop is rows 0.40 to 0.84 of the cell, so its lower edge (the root the gas vents from) sits 0.40 of the crop
# height from the picture centre. The directional flip puts that lower edge at the +up end of the quad, so a picture
# whose root is on the plating has its centre 0.40 of its height along the surface normal from that plating. The old
# fixed share of the ship's length (0.42 of 0.85 L) offset the picture centre, and the gas root was another 0.40 of the
# picture height further out, so the gas floated off the hull. P3-16 (issue 365) rebakes these pictures and must redo
# this number. The shader slides the picture by it (root_shift, issue 4183), so the picture's origin is the root itself.
const VENT_ROOT_FRAC := 0.40

const SLAG := """
shader_type spatial;
render_mode cull_disabled, depth_draw_always, fog_disabled;
global uniform float fx_gain;
uniform float heat = 0.0;
uniform int cap_kind = 0; // 0: metal, 1: glass, 2: flesh
uniform float section_scale = 1.0;
uniform bool cold_soot = false;
uniform vec3 cap_albedo = vec3(0.32);
uniform vec3 cap_bone;
uniform bool chorus_rupture = false;
uniform bool cold_debris = false;
uniform vec3 rupture_tissue;
uniform vec3 rupture_tissue_edge;
uniform vec3 rupture_chitin;
uniform vec3 rupture_ichor;
uniform sampler2D section_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 section_albedo_tint : source_color = vec4(1.0);
uniform sampler2D section_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D section_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool section_has_normal = false;
uniform bool section_has_orm = false;
uniform bool section_has_albedo = false;
uniform float section_shadow_gap = 0.0;
uniform bool plate_on = false;
uniform sampler2D plate_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plate_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// R367: the seam's heat in the faction's death colours (defaults for an unstyled hull).
uniform vec3 heat_cool = vec3(0.12, 0.025, 0.013);
uniform vec3 heat_hot = vec3(0.95, 0.40, 0.09);
uniform vec3 heat_white = vec3(0.94, 0.84, 0.64);
uniform float heat_peak = 0.55;
uniform float cool_pow = 1.6;
varying vec3 slag_p;
varying vec3 slag_band;
void vertex() { slag_p = VERTEX; slag_band = COLOR.rgb; }
""" + RUPTURE.TISSUE + RUPTURE.INTERIOR_TISSUE + RUPTURE.SECTION + RUPTURE.SECTION_UNIFORMS + RUPTURE.SECTION_DEPTH + """
// Continuous waves break the seam into runs. No per-cell noise on the light.
float bends(vec3 p) {
	return 0.5 + 0.3 * sin(dot(p, vec3(19.0, 11.0, 23.0)))
		+ 0.2 * sin(dot(p, vec3(-31.0, 21.0, 9.0)) + 1.7);
}
void fragment() {
	vec3 p = slag_p / max(section_scale, 0.001);
	float coarse = bends(p);
	bool rib = slag_band.x > 0.4 && slag_band.x < 0.53;
	bool deck = slag_band.x >= 0.53 && slag_band.x < 0.68;
	bool lip = slag_band.x < 0.4;
	float temperature = clamp(heat, 0.0, 1.0);
	float edge = smoothstep(0.78, 1.0, slag_band.y);
	if (cap_kind == 2) {
		float fibre = pow(abs(sin(dot(p, vec3(41.0, 67.0, 29.0)) + coarse * 8.0)), 6.0);
		vec3 flesh = cap_albedo * mix(0.40, 1.20, coarse * 0.7 + fibre * 0.3);
		ALBEDO = rib ? cap_bone * (0.65 + coarse * 0.35) : flesh;
		ROUGHNESS = 0.74;
		if (chorus_rupture) {
			vec3 strata = tissue_structure(p * 4.0);
			float depth = lip ? 0.24 : (rib ? 0.40 : 0.88);
			float membrane = lip ? 0.78 : strata.z * strata.x * 0.40;
			float grain = strata.x * 0.58 + coarse * 0.26 + fibre * 0.16;
			float seep = lip || rib ? 0.0 : strata.z * (1.0 - strata.x) * 0.36;
			vec3 flesh_layers = tissue_albedo(rupture_tissue, rupture_tissue_edge, membrane, grain);
			flesh_layers = mix(flesh_layers * (1.0 - 0.34 * strata.y), rupture_ichor * 0.57, seep);
			ALBEDO = rib ? rupture_chitin * mix(0.40, 1.16, coarse) : flesh_layers;
			AO = tissue_occlusion(depth, grain);
			ALBEDO *= mix(0.62, 1.0, AO);
			AO_LIGHT_AFFECT = 0.5;
			ROUGHNESS = rib ? mix(0.71, 0.60, coarse) : mix(0.76, 0.59, seep);
			SPECULAR = 0.17 * AO;
		}
		if (section_has_albedo) {
			vec3 trim = texture(section_albedo, UV).rgb * section_albedo_tint.rgb;
			ALBEDO = mix(ALBEDO, trim * (lip ? 0.92 : 0.74), 0.68);
		}
		if (section_has_orm) {
			vec3 orm = texture(section_orm, UV).rgb;
			AO = mix(1.0, max(orm.r, 0.42), 0.72) * (chorus_rupture ? AO : 1.0);
			AO_LIGHT_AFFECT = 0.5;
			ROUGHNESS = max(0.57, mix(ROUGHNESS, orm.g, 0.55));
		}
		if (section_has_normal) {
			NORMAL_MAP = texture(section_normal, UV).rgb;
			NORMAL_MAP_DEPTH = 0.72;
		}
		METALLIC = 0.0;
	} else {
		// Baked joint strips encode the two sides of the rim in red, not the roles
		// of the fitted section kit. Their blue channel is 1 at both ends.
		bool joint = slag_band.z > 0.99;
		if (joint) { lip = slag_band.y > 0.62; }
		bool machine = !joint && slag_band.x > 0.80 && slag_band.x < 0.84;
		bool core = !joint && slag_band.x >= 0.84 && slag_band.x < 0.89;
		int layer_role = lip ? 3 : (joint ? 0 : (rib || machine || core ? 2 : (deck ? 1 : 0)));
		bool backing = layer_role == 0;
		// The weld is sealed at the real edge. Sample light just off the
		// backing/liner to keep the adjoining skin out of its own shadow lookup.
		if (backing) { LIGHT_VERTEX = VERTEX + NORMAL * section_shadow_gap; }
		// Torn lips, peeled plates and backing are dark Sunward iron, without room trim panel lines.
		bool plate_face = plate_on && cap_kind == 0 && (lip || backing);
		float nominal_depth = lip ? 0.06 : (rib ? 0.50 : (deck ? 0.30 : 0.90));
		float plane_depth = section_depth(rupture_depth_plane, slag_p, nominal_depth);
		// Each opening has its own fit. Do not let a plane for the opposite side of a middle piece
		// make this lip or backing swap depths.
		float fitted_depth = joint ? 1.0 - slag_band.y : (slag_band.z > 0.0 ? slag_band.z : nominal_depth);
		float depth = mix(fitted_depth, plane_depth, 0.26);
		vec4 finish;
		vec3 grain_p = p * 7.0;
		mat3 roles = mat3(interior_hardware[2], interior_roles[1],
			machine ? interior_hardware[0] : (core ? interior_hardware[1] : interior_roles[2]));
		ALBEDO = section_colour(grain_p, depth, layer_role, roles, interior_cut,
			interior_light_depth, interior_wall_max, finish);
		AO = finish.x;
		AO_LIGHT_AFFECT = 0.6;
		ROUGHNESS = mix(min(1.0, interior_roughness + 0.20), interior_roughness * 0.70, finish.y);
		SPECULAR = (backing ? 0.10 : mix(0.18, 0.36, finish.y)) * AO;
		METALLIC = backing ? 0.0 : (lip ? 0.56 : 0.32);
		if (cap_kind == 1) {
			if (!backing && !core) { ALBEDO = mix(ALBEDO, cap_albedo * (0.18 + 0.43 * AO), 0.24); }
			ALBEDO *= section_prism(grain_p, depth, finish.y, interior_prism);
			// Preserve pearl on the torn edge, show ribs and panes through the opening,
			// and leave the wall in their shadow instead of presenting it as a face.
			ALBEDO *= backing ? 0.36 : 1.0;
			float frost = lip ? (0.42 + 0.58 * edge) * (0.62 + 0.38 * coarse) : 0.0;
			ALBEDO = mix(ALBEDO, interior_cut[1], frost * 0.48);
			ROUGHNESS = lip ? mix(0.52, 0.32, frost) : mix(0.25, 0.54, depth);
			CLEARCOAT = lip ? 0.64 : (backing ? 0.0 : 0.28);
			CLEARCOAT_ROUGHNESS = 0.28;
			METALLIC = 0.0;
			EMISSION = heat_hot * edge * (0.24 + 0.38 * coarse) * temperature * temperature * fx_gain;
			if (core) { EMISSION += section_light(interior_light, finish.z, 0.18); }
		} else {
			if (cold_soot) {
				float soot = (1.0 - temperature * temperature) * (1.0 - depth) * (0.32 + 0.44 * finish.y);
				ALBEDO = mix(ALBEDO, interior_cut[2] * 0.48, soot);
				ROUGHNESS = mix(ROUGHNESS, 1.0, soot);
				METALLIC *= 1.0 - soot;
			}
			float structure = 1.0 - finish.w * 0.6;
			vec3 hot = mix(heat_cool, heat_hot, smoothstep(0.10, 0.72, temperature));
			hot = mix(hot, heat_white, 0.18 * smoothstep(0.82, 1.0, temperature));
			float seam = edge * mix(0.06, 1.0, smoothstep(0.27, 0.68, coarse));
			float glow = heat_peak * pow(temperature, cool_pow) * seam * structure;
			EMISSION = min(hot * glow, vec3(heat_peak)) * fx_gain;
			if (core) { EMISSION += section_light(interior_light, finish.z, 0.07); }
		}
		// The trim supplies a fine finish, not the deck layout. Keep its panel edges
		// out of broad backing faces and leave all silhouette detail to the kit.
		float trim_weight = plate_face ? 0.0 : (backing ? 0.32 : 0.70);
		if (plate_face) {
			vec3 plate = texture(plate_albedo, UV).rgb;
			NORMAL_MAP = texture(plate_normal, UV).rgb;
			NORMAL_MAP_DEPTH = 0.30;
			// Peeled plates have no hot edge. Keep the baseline scorch on those faces too.
			float scorch = lip ? max(edge, 0.55 + 0.3 * coarse) : edge * 0.6;
			ALBEDO = plate * (backing ? 0.7 : 1.0) * mix(1.0, 0.45, clamp(scorch, 0.0, 1.0));
			AO = backing ? 0.7 : 0.8;
			ROUGHNESS = mix(0.78, 0.92, scorch);
			// Issue 2966 r10: geometric specular antialiasing (the breach's plate parts do the same, fx_shaders.gd), so
			// a thin bent lip never sparkles silver where its normal turns faster than a pixel.
			vec3 dn = fwidth(NORMAL);
			ROUGHNESS = sqrt(clamp(ROUGHNESS * ROUGHNESS + min(2.0 * dot(dn, dn), 0.25), 0.0, 1.0));
			METALLIC = 0.6;
			SPECULAR = 0.35 * AO;
		}
		if (section_has_orm && !plate_face) {
			vec3 orm = texture(section_orm, UV).rgb;
			AO *= mix(1.0, max(orm.r, 0.45), trim_weight);
			ROUGHNESS = mix(ROUGHNESS, orm.g, trim_weight);
		}
		if (section_has_normal && !plate_face) {
			NORMAL_MAP = texture(section_normal, UV).rgb;
			NORMAL_MAP_DEPTH = trim_weight;
		}
	}
	// A dim read on structure in deep shadow. It does not turn a cold wall into a light source.
	if (cap_kind == 2) { EMISSION += ALBEDO * 0.08; }
	if (chorus_rupture) { EMISSION = vec3(0.0); }
	if (cold_debris) { EMISSION = vec3(0.0); }
}
"""

# ---------------------------------------------------------------- setup

static func setup_physics(fx) -> void:
	var st: Dictionary = fx.dstate
	st["bounce"] = PhysicsMaterial.new()
	(st["bounce"] as PhysicsMaterial).bounce = 0.4
	(st["bounce"] as PhysicsMaterial).friction = 0.4
	st["debris_mat"] = DEBRIS.plate_material()
	# Issue 462: the tear's shader is made here, at battle load, not on the first death frame (a 63 ms first death on
	# the fleet probe before this).
	st["tear_mat"] = fx.mat(SH.TEAR, 1)
	if fx.death_story:
		st["tear_strain_mat"] = fx.mat(SH.tear_strain_code(), 1, "", "death strain tear")
	st["debris_shapes"] = []
	st["debris_meshes"] = []
	var r = RandomNumberGenerator.new()
	r.seed = 77
	# three sizes, four torn shapes each (r5: three meshes in all made every plate the same hexagon)
	for sz in [0.45, 0.8, 1.2]:
		var shapes: Array = []
		var meshes: Array = []
		for v in DEBRIS_VARIANTS:
			var sm = shard_mesh(r, sz)
			shapes.append(safe_convex(sm[1]))
			meshes.append(sm[0])
		st["debris_shapes"].append(shapes)
		st["debris_meshes"].append(meshes)
	st["debris"] = []
	st["debris_next"] = 0
	st["wrecks"] = []
	st["anchors"] = {}
	st["physics_on"] = fx.quality != "low"


# ---------------------------------------------------------------- hull decorations

static func atlas_band(length: float) -> String:
	return HT.fx_band("", length)


# Load once per FX session. No image decode or shader compilation on a death frame.
static func flipbook_material(fx, kind: String, band := "capital") -> ShaderMaterial:
	var rel := "death/" + band + "/" + kind + "_"
	if route_texture(fx, rel + "color.png") != null:
		return route_material(fx, SH.DEATH_FLIPBOOK, rel)
	var m: ShaderMaterial = fx.mat(SH.DEATH_FLIPBOOK, 2, "#define COMPAT\n" if fx.compat else "", "flipbook " + band + "/" + kind)
	for key in ["color", "flow", "thickness"]:
		var path: String = ATLAS_DIR + band + "/" + kind + "_" + key + ".png"
		var textures: Dictionary = fx.dstate.get("death_atlases", {})
		if not textures.has(path): textures[path] = load(path)
		fx.dstate["death_atlases"] = textures
		m.set_shader_parameter({"color": "atlas", "flow": "motion", "thickness": "thickness"}[key], textures[path])
	return m


# Production seeds load imported resources. The optional comparison folder loads external PNGs and returns null
# for missing kinds. Production callers never depend on VS_FX_ATLAS.
static func route_texture(fx, rel: String, seed_index := -1) -> Texture2D:
	if seed_index >= 0:
		var path := "res://fx/atlases/rebake/s%d/" % seed_index + rel
		var textures: Dictionary = fx.dstate.get("production_atlases", {})
		if not textures.has(path): textures[path] = load(path)
		fx.dstate["production_atlases"] = textures
		return textures[path]
	if String(fx.fx_atlas) == "":
		return null
	var path := String(fx.fx_atlas).path_join(rel)
	var cache: Dictionary = fx.dstate.get("route_atlases", {})
	if not cache.has(path):
		var img: Image = Image.load_from_file(path) if FileAccess.file_exists(path) else null
		cache[path] = ImageTexture.create_from_image(img) if img != null else null
		fx.dstate["route_atlases"] = cache
	return cache[path]


# Three maps with baked colour and heat. The meta tells callers to sample the whole cell and keep the shader define.
static func route_material(fx, code: String, rel: String, production := false, seed_index := -1) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(code, 2, ("#define COMPAT\n" if fx.compat else "") + "#define ROUTE_BAKED\n", "route " + rel)
	if rel.is_empty():
		m.set_meta("route", true)
		return m
	if production and seed_index < 0: seed_index = fx.rng.randi_range(0, 2)
	for key in ["color", "flow", "thickness"]:
		m.set_shader_parameter({"color": "atlas", "flow": "motion", "thickness": "thickness"}[key], route_texture(fx, rel + key + ".png", seed_index))
	m.set_meta("route", true)
	return m


# ---------------------------------------------------------------- R367 (issue 1399): a faction's own death
# A faction's death style comes from faction_looks.json ("death"), the one file the ships, engines, shields and damage
# already take their colours from. A faction without one keeps today's shared orange fire. Colours are linear RGB.
static var _styles: Dictionary = {}   # not GPU: per-faction death colours and numbers only
# R398 (issue 1394, Ryan Nov 21, option B: "B but why is there smoke and haze?", then "No vapour. The whole hull shouldn't
# glow green either. Just specific affected areas"): a metal hull killed by acid or spines (rules killCause "melt") dies
# in the acid's look: no tear, no strain crack, no faction break, the glow only where the acid hit (MELT_GLOW),
# a soft pale bloom (never the hard white core), no fire, no smoke, no vapour. Chorus hulls keep their
# own rupture.
const MELT_STYLE := {"style": "melt",
	"rim": Color(0.45, 0.62, 0.10), "spark": Color(0.55, 0.65, 0.12), "light": Color(0.70, 0.85, 0.45), "smoke": 0.0, "prism": 0.0}


# Ryan, Nov 22 2026 5:39 AM CT, on the 1394D sheets: "I like everything about it except I think it might still be good
# to have the faction specific explosion when it breaks off. Like the engines and weapons are cooking off." While a
# cook-off blast is drawn (_core_flash, _blast, _fac_pop) an acid kill reads its faction's own colours. Eclipse also
# uses its own violet on the melt overlay and wreck heat.
static var _boom := 0


# A cook-off colour looked up outside a blast (Artoo on PR 1646: a secondary's light and sparks took the melt tint).
static func boom_col(src, key: String, fallback: Color) -> Color:
	_boom += 1
	var c := dcol(src, key, fallback)
	_boom -= 1
	return c


# The faction's own death style even on an acid kill: its cook-off beats (Sunward magazine pops, Navy arcs across the break,
# Glasswright light spilling from the core, Eclipse's guttering dim) still play when an acid-killed hull breaks off (Ryan,
# Nov 22: "the faction specific explosion when it breaks off"; the 1394G sheets showed big hulls breaking with none).
static func boom_style(src) -> String:
	_boom += 1
	var st := str(dstyle(src).get("style", ""))
	_boom -= 1
	return st


static func melting(src) -> bool:
	return src is Object and is_instance_valid(src) and src.has_meta("death_melt")

static func dstyle(src) -> Dictionary:
	if not (src is Object) or not is_instance_valid(src): return {}
	if src.has_meta("death_melt") and _boom == 0:
		if src.faction == "eclipse":
			return _faction_style(src).merged({"style": "melt", "smoke": 0.0}, true)
		return MELT_STYLE
	var style := _faction_style(src)
	if style.get("style") == "rupture" and (not RUPTURE.enabled() or ("squadron" in src and src.squadron)):
		return {}
	return style


static func rupture_palette(src, faction := "") -> Dictionary:
	if not RUPTURE.enabled():
		return {}
	if is_instance_valid(src):
		return RUPTURE.palette(src.fac.get("interior", {})) if dstyle(src).get("style") == "rupture" else {}
	if FLOOK_W.has(faction):
		return RUPTURE.palette(RUPTURE.interior_of(faction))
	return {}


static func _read_style(raw: Variant) -> Dictionary:
	var st := {}
	if raw is Dictionary:
		for k in raw:
			var v = raw[k]
			st[k] = Color(float(v[0]), float(v[1]), float(v[2])) if v is Array and (v as Array).size() >= 3 else v
	return st


static func _faction_style(src) -> Dictionary:
	if not ("fac" in src) or not ("faction" in src) or not (src.fac is Dictionary): return {}
	var raw = (src.fac as Dictionary).get("death")
	if raw is Dictionary and raw.get("style") == "rupture":
		return _read_style(raw)
	var key := str(src.faction)
	if _styles.has(key): return _styles[key]
	var st := _read_style(raw)
	_styles[key] = st
	return st


# A colour of the dying ship's own death, or today's.
static func dcol(src, key: String, today: Color) -> Color:
	var v = dstyle(src).get(key)
	return v if v is Color else today


# The share of a death's smoke this faction keeps (1 today).
static func dsmoke(src) -> float:
	if melting(src): return 0.0   # R398: an acid kill has no smoke, even in its faction's cook-off blasts
	return FLOOK_W.smoke(src.faction if is_instance_valid(src) else FLOOK_W.FALLBACK)


# The cap (slag) shader's heat colours from a death style: the rim colour hot, a darker cool and a whiter white.
static func _style_heat(m: ShaderMaterial, st: Dictionary, prefix: String) -> void:
	var rim = st.get("rim")
	if not (rim is Color): return
	m.set_shader_parameter(prefix + "cool", (rim as Color) * 0.12)
	m.set_shader_parameter(prefix + "hot", rim)
	m.set_shader_parameter(prefix + "white", (rim as Color).lerp(Color(1, 1, 1), 0.7))


# Every death picture is pooled: set (or reset) the faction's colours each time one is taken.
static func _style_pic(m: ShaderMaterial, src) -> void:
	var st := dstyle(src)
	var hue := FLOOK_W.core(src.faction if is_instance_valid(src) else FLOOK_W.FALLBACK)
	var hot := hue.lerp(Color.WHITE, 0.58)
	m.set_shader_parameter("fac_fire", Color(hot.r, hot.g, hot.b, 1.0 if is_instance_valid(src) else 0.0))
	m.set_shader_parameter("fac_mid", hue)
	m.set_shader_parameter("fac_prism", float(st.get("prism", 0.0)))
	m.set_shader_parameter("fac_smoke", 0.0 if is_instance_valid(src) else 1.0)


static func flipbook(fx, p: Vector3, n: Vector3, size: float, kind: String, life: float, velocity := Vector3.ZERO, strength := 1.0, band := "capital", src = null, root_on_surface := false, staged := false, frame = null, pool_tag := "", impact_maps := {}) -> Node3D:
	var b: String = "small" if band == "destroyer" else band
	var key: String = ("fbs|" + b) if staged else ("fb|" + b + "|" + kind + "|" + pool_tag)
	# Issue 461 (carried from issue 484, Board comment on 507): the core flash always uses the lopsided baked seed
	# (s0), turned at random. Two of the three seeds are the round "flower" of equal puffs, which read as a ring of
	# identical puffs at about 2.3 s on a capital death ("a little too even and weird", Ryan, Nov 11).
	var make := (func() -> ShaderMaterial: return route_material(fx, SH.DEATH_FLIPBOOK, "death/" + b + "/flash_", true, 0)) if staged \
		else (func() -> ShaderMaterial: return flipbook_material(fx, kind, b))
	var mi: MeshInstance3D
	if staged and not impact_maps.is_empty():
		# The authored and stock materials have separate banks under the same staged picture key.
		mi = fx.pictures().take(fx, key, PILOT.card_material.bind(fx, impact_maps), "fx_baked_" + kind, "sunward_impact")
	else:
		mi = fx.picture(key, make, "fx_baked_" + kind)
	mi.set_meta("fx_picture_kind", kind)
	mi.extra_cull_margin = size * 3.0 + velocity.length() * life
	var m := mi.material_override as ShaderMaterial
	if staged:
		m.set_shader_parameter("pic_spin", fx.rng.randf() * TAU)
		m.set_shader_parameter("size_divisor", 0.80)
		mi.extra_cull_margin = 100.0
	_style_pic(m, src)
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("extent", size)
	m.set_shader_parameter("intensity", strength)
	m.set_shader_parameter("plasma", 1.0 if kind == "flash" else 0.0)
	m.set_shader_parameter("directional", 1.0 if kind == "vent" else 0.0)
	# The simulation occupies only about a fifth of each baked cell. Sampling
	# its padded cell made a nominal 70-pixel core just 13 pixels wide.
	m.set_shader_parameter("atlas_rect", Vector4(0.36, 0.40, 0.28, 0.44) if kind == "vent" else Vector4(0.38, 0.38, 0.24, 0.24))
	if m.has_meta("route"):
		m.set_shader_parameter("atlas_rect", Vector4(0.0, 0.0, 1.0, 1.0))
	# A death vent is rooted on the real plating: the gas leaves the ship outward, so the picture is turned to put its
	# measured root on the hull and its plume along +n. Weapons keep the old tip-on-the-surface offset.
	var up: Vector3 = -n if (root_on_surface and kind == "vent") else n
	m.set_shader_parameter("tear_normal", up)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("min_pixels", 70.0 if kind == "flash" else 0.0)
	m.set_shader_parameter("root_shift", (-VENT_ROOT_FRAC if root_on_surface else 0.42) if kind == "vent" else 0.0)
	mi.global_position = p
	mi.set_meta("gas_root", p)
	fx.later(fx.now + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	# Every picture the death spawns is entered in the stray puff guard. The root is the point the gas leaves, not the
	# picture centre, so a floating picture cannot pass just because its frame happens to be near the hull.
	if frame is Transform3D: mi.set_meta("spawn_frame", frame)
	if src != null and frame is Transform3D:
		fx.record_spawn(src, mi.get_meta("gas_root"), false, frame)
	elif src != null:
		fx.record_spawn(src, mi.get_meta("gas_root"))
	return mi


# The thermal tear throws shared sparks off its normal. The GPU emitter below is only gas.
static func tear_particles(fx, p: Vector3, n: Vector3, L: float, inherited: Vector3, sparks_only := false, src = null) -> void:
	if fx.quality == "low":
		return
	var faction: String = src.faction if src != null else "sunward"
	# Issue 3887 (RULEBOOK 6.9a): the tear's sparks are authored thread sprays rooted on the tear and thrown off its normal
	# (were 16 to 32 analytic spark streaks, or the opt-in code-drawn curved strips). They never touched the shared stream.
	var tint: Color = fx.spark_colour(faction, fx.SparkRole.DEATH)
	var tangent := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	if faction != "glasswrights" and tint.a > 0.0:
		for j in (3 if fx.quality == "max" else 2):
			var d := n if j == 0 else (n + tangent.rotated(n, PI * float(j)) * 0.3).normalized()
			BEATS.piece(fx, src, "tear_sparks", str(BEATS.THREAD_KIND.get(faction, "lw_impact_threads_macro")), p, d,
				fx.now + 0.02 * j, L * 0.22 / BEATS.REACH_SHARE, 0.5, tint, 1.7, inherited, 1.0)
	if not sparks_only:
		gas_puff(fx, src, p, n, fx.now, L * 0.35, 0.9, inherited)


# ---------------------------------------------------------------- debris bodies (Jolt)

static func shard_mesh(rng: RandomNumberGenerator, size: float) -> Array:
	# a torn plate: a ragged outline (notches and teeth, stretched along one axis), creased once so it reads bent
	var n = rng.randi_range(9, 13)
	var ring_pts: Array = []
	var angs: Array = []
	for i in n:
		angs.append(TAU * (i + rng.randf_range(-0.35, 0.35)) / n)
	angs.sort()
	var stretch := rng.randf_range(1.2, 1.9)
	for i in angs.size():
		var a: float = angs[i]
		var r = size * rng.randf_range(0.3, 0.6) * (0.62 if (i % 3 == 1 and rng.randf() < 0.7) else 1.0)
		ring_pts.append(Vector2(cos(a) * r * stretch, sin(a) * r))
	var th = size * rng.randf_range(0.05, 0.1)
	var crease := rng.randf_range(-0.2, 0.25) * size
	var bend := rng.randf_range(0.3, 0.9) * (1.0 if rng.randf() < 0.5 else -1.0)
	var st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts = PackedVector3Array()
	for side in [1.0, -1.0]:
		var y: float = th * 0.5 * side
		for i in n:
			var a2: Vector2 = ring_pts[i]
			var b2: Vector2 = ring_pts[(i + 1) % n]
			var tri = [Vector3(0, y, 0), Vector3(a2.x, y, a2.y), Vector3(b2.x, y, b2.y)]
			if side < 0.0:
				tri = [tri[0], tri[2], tri[1]]
			for k in 3:
				# vertex colour r: 0 at the plate's middle, 1 on its torn rim (the debris shader glows only the rim); g 0 on a
				# face, b 1 on the outer face. UV: the flat plate (issue 3064: the hull chart is laid on it before the fold).
				st.set_color(Color(0.0 if tri[k].x == 0.0 and tri[k].z == 0.0 else 1.0, 0.0, 0.5 + 0.5 * side))
				st.set_uv(Vector2(tri[k].x, tri[k].z))
				st.add_vertex(_fold(tri[k], crease, bend))
		for v in ring_pts:
			pts.append(_fold(Vector3(v.x, y, v.y), crease, bend))
	for i in n:
		var a3: Vector2 = ring_pts[i]
		var b3: Vector2 = ring_pts[(i + 1) % n]
		var q = [Vector3(a3.x, th * 0.5, a3.y), Vector3(b3.x, th * 0.5, b3.y), Vector3(b3.x, -th * 0.5, b3.y), Vector3(a3.x, -th * 0.5, a3.y)]
		for tri in [[q[0], q[2], q[1]], [q[0], q[3], q[2]]]:
			for v in tri:
				# the torn wall: rim 1, wall 1, and b runs from the inner face (0) to the outer face (1) across it
				st.set_color(Color(1.0, 1.0, 1.0 if v.y > 0.0 else 0.0))
				st.set_uv(Vector2(v.x, v.z))
				st.add_vertex(_fold(v, crease, bend))
	st.generate_normals()
	return [st.commit(), pts]


# Bend a plate along the line x = crease (the part past it lifts by `bend` per unit), as torn plating folds.
static func _fold(v: Vector3, crease: float, bend: float) -> Vector3:
	var d := v.x - crease
	if d <= 0.0:
		return v
	var c := cos(bend)
	var s := sin(bend)
	return Vector3(crease + d * c - v.y * s, d * s + v.y * c, v.z)


# `damp` (issue 1077's prototype): the plates slow and settle instead of drifting off for good; 0, the default, is today's
# constant drift. A pooled plate takes the damping of the death that last threw it.
static func spawn_debris(fx, pos: Vector3, vel: Vector3, count: int, size: float, damp := 0.0, piece := {}) -> void:
	var t0 := Time.get_ticks_usec()
	_spawn_debris_inner(fx, pos, vel, count, size, damp, piece)
	fx.pend("debris", t0)


static func _spawn_ship_debris(fx, s, pos: Vector3, vel: Vector3, count: int, size: float, damp: float, no_cut := false, frame = null) -> void:
	# The pilots throw their own cut skin and painted scrap. Issue 3064 run 2 (Neon look r1): the real Sunward tear and
	# Glasswright shard deaths also throw a few Jolt plates in the hull's own finish (they threw none, so the slice ships
	# showed no change); capped so the authored scrap and the real cut stay the main read.
	var key := PILOT.death_key(s)
	if not no_cut and (_glass_shard_death(s) or _sunward_tear(s)): count = mini(count, PILOT_PLATES)
	var shared := _debris_spec(s)
	var spec := shared.duplicate()
	var pose: Transform3D = frame if frame is Transform3D else s.xf()
	var n: Vector3 = (pos - pose * s.hull.c).normalized()
	spec["surface_finish"] = FRAGMENTS.plate_source(s, pos, n if not n.is_zero_approx() else Vector3.UP, pose)
	# Issue 3064: keep the first finish found, so a later beat after the hull is hidden still wears it.
	if not spec["surface_finish"].is_empty() and not spec["surface_finish"].has("default") and shared.get("surface_finish", {}).is_empty():
		shared["surface_finish"] = spec["surface_finish"].duplicate()
	if _pilot_surface_death(s):
		if not pos.is_finite(): return
		pose = frame if frame is Transform3D else _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
		fx.record_surface_origin(s, "death debris", pos, pose)
		if no_cut and not key.is_empty():
			if not PILOT.no_cut_scrap(fx, s, key, pose, pos, vel, size):
				_spawn_pilot_fallback(fx, s, pos, vel, size, damp, pose, spec)
			return
		spec = spec.merged({"surface_origin": true})
	spawn_debris(fx, pos, vel, count, size, damp, spec)


const PILOT_PLATES := 3   # most Jolt plates one pilot-death throw adds beside the authored scrap (issue 3064 run 2)


static func _spawn_pilot_fallback(fx, s, p: Vector3, v: Vector3, size: float, damp: float, frame = null, piece := {}) -> void:
	if frame is Transform3D: fx.record_surface_origin(s, "death debris", p, frame)
	if piece.is_empty(): piece = _debris_spec(s).duplicate()
	if piece.get("surface_finish", {}).is_empty():
		# Issue 3064: the fallback shard reads the hull where it leaves, like every other plate.
		var pose: Transform3D = frame if frame is Transform3D else s.xf()
		var n: Vector3 = (p - pose * s.hull.c).normalized()
		piece = piece.merged({"surface_finish": FRAGMENTS.plate_source(s, p, n if n.is_finite() and not n.is_zero_approx() else Vector3.UP, pose)}, true)
	if fx.dstate.get("physics_on", false):
		spawn_debris(fx, p, v, 1, size, damp, piece.merged({"surface_origin": true}))
	else:
		# Low quality keeps one kinematic chip with the same finish as the rigid shard.
		var chip := MeshInstance3D.new()
		chip.name = "pilot_cold_cut_chip"
		chip.mesh = fx.dstate["debris_meshes"][0][0]
		DEBRIS.dress_plate(fx, chip, piece, _debris_rim(piece))
		var pose: Transform3D = frame if frame is Transform3D else s.xf()
		PILOT.throw_scrap(fx, chip, pose, p, v, size)


static func _pilot_surface_death(s) -> bool:
	return s != null and s.faction in ["sunward", "glasswrights"] and not s.squadron


static func _glass_shard_death(s) -> bool:
	return PILOT.death_key(s) == PILOT.GLASS and s.death_big and not melting(s)


static func _death_contact(fx, s, hint: Vector3, outward: Vector3) -> Dictionary:
	var kill: Dictionary = s.get_meta("death_kill", {})
	var contact: Variant = kill.get("contact")
	var last: Array = s.get_meta("last_hit", [])
	var fresh: bool = last.size() >= 3 and fx.now - float(last[2]) < 6.0
	var use_last: bool = not (contact is Vector3 and contact.is_finite()) and fresh
	if use_last: contact = last[0]
	if contact is Vector3 and contact.is_finite():
		var side: Vector3 = contact - s.hull.c
		if use_last and last[1] is Vector3 and not (last[1] as Vector3).is_zero_approx():
			side = -last[1]
		return s.hull.contact_surface(contact, side, true)
	return s.hull.contact_surface(hint, outward, true)


static func _glass_tell_origin(fx, s) -> Vector3:
	var view := Vector3(0.0, 1.0, 1.0).normalized()
	if is_instance_valid(fx.camera): view = (s.xf().affine_inverse() * fx.camera.global_position - s.hull.c).normalized()
	return _death_contact(fx, s, s.hull.c, view + Vector3.RIGHT * 0.30).get("p", Vector3.INF)


static func _source_rim_layer(s) -> int:
	if s == null or str(s.faction) == "glasswrights":
		return 0
	var rim_soft := false
	for m in s.meshes:
		if not is_instance_valid(m) or not (m is GeometryInstance3D):
			continue
		var ly := STAGE_IN.visible_layers(m as GeometryInstance3D)
		if ly & RENDER_LOOK.RIM_SOFT_LAYER:
			return RENDER_LOOK.RIM_SOFT_LAYER
		if ly & RENDER_LOOK.RIM_LAYER:
			return RENDER_LOOK.RIM_LAYER
		var mi := m as MeshInstance3D
		if mi != null and mi.mesh != null:
			for si in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(si)
				if mat != null and mat.has_meta("look_rim_none"):
					return 0
				if mat != null and mat.has_meta("look_rim_soft"):
					rim_soft = true
	return RENDER_LOOK.RIM_SOFT_LAYER if rim_soft else RENDER_LOOK.RIM_LAYER


static func _debris_spec(s) -> Dictionary:
	if not s.has_meta("death_debris"):
		# Issue 3064 / 4125: every faction's plates wear the hull finish found at the throw (dress_plate) and its rim layer.
		var piece := {"leash": s.id, "dstyle": dstyle(s), "faction": s.faction, "rim_layer": _source_rim_layer(s)}
		s.set_meta("death_debris", piece)
	return s.get_meta("death_debris")


static func _debris_rim(piece: Dictionary) -> Color:
	var rim = piece.get("dstyle", {}).get("rim")
	return rim if rim is Color else FLOOK_W.core(str(piece.get("faction", FLOOK_W.FALLBACK)))


static func _spawn_debris_inner(fx, pos: Vector3, vel: Vector3, count: int, size: float, damp: float, piece: Dictionary) -> void:
	var st: Dictionary = fx.dstate
	if not bool(st.get("physics_on", false)) or count <= 0:
		return
	var pool: Array = st["debris"]
	fx.wake_physics()
	var awake: Dictionary = st.get("debris_awake", {})
	st["debris_awake"] = awake
	var sc = 0 if size < 0.3 * fx.unit else (1 if size < 0.6 * fx.unit else 2)
	for i in count:
		var b: RigidBody3D
		if pool.size() < DEBRIS_CAP:
			var body_start := Time.get_ticks_usec()
			b = RigidBody3D.new()
			b.gravity_scale = 0.0
			b.axis_lock_linear_y = true
			b.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
			b.mass = 0.3 + 0.4 * sc
			b.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
			b.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
			b.angular_damp = 0.0
			b.linear_damp = 0.0
			b.can_sleep = true
			b.collision_layer = DEBRIS_LAYER
			b.collision_mask = HULL_LAYER   # issue 1237: plates never test each other (hulls and wreck sections still knock them)
			b.physics_material_override = st["bounce"]
			var vi: int = fx.rng.randi() % DEBRIS_VARIANTS
			var cs = CollisionShape3D.new()
			cs.name = "shape"
			cs.shape = st["debris_shapes"][sc][vi]
			b.add_child(cs)
			fx.pend("debris:body_create", body_start)
			var mesh_start := Time.get_ticks_usec()
			var mi = MeshInstance3D.new()
			mi.name = "mesh"
			mi.mesh = st["debris_meshes"][sc][vi]
			mi.material_override = st["debris_mat"]
			b.add_child(mi)
			fx.pend("debris:mesh_bind", mesh_start)
			b.set_meta("debris_sc", sc)
			var install_start := Time.get_ticks_usec()
			fx.phys_root.add_child(b)
			fx.pend("debris:tree_install", install_start)
			b.sleeping_state_changed.connect(_remember_woken_plate.bind(fx, b))
			pool.append(b)
		else:
			var slot := int(st["debris_next"])
			b = pool[slot]
			st["debris_next"] = (slot + 1) % DEBRIS_CAP
			# Issue 1237 (Neon F7.1): a recycled plate takes this throw's size (it kept the last one's, so a frigate
			# could throw a capital's plate).
			if int(b.get_meta("debris_sc", -1)) != sc:
				var vi: int = slot % DEBRIS_VARIANTS   # no random draw: the effect seed's sequence is unchanged
				(b.get_node("shape") as CollisionShape3D).shape = st["debris_shapes"][sc][vi]
				(b.get_node("mesh") as MeshInstance3D).mesh = st["debris_meshes"][sc][vi]
				b.mass = 0.3 + 0.4 * sc
				b.set_meta("debris_sc", sc)
		if not b.has_meta("leash_offset") or int(b.get_meta("leash_mesh_size", -1)) != sc:
			_cache_leash_geometry(b)
			b.set_meta("leash_mesh_size", sc)
		var d: Vector3 = fx.rdir()
		d.y = 0.0
		d = d.normalized()
		var origin: Vector3 = pos if piece.get("surface_origin", false) else pos + d * 0.3 * fx.unit
		b.global_transform = Transform3D(Basis(d, fx.rng.randf() * TAU), origin)
		# issue 1466 (Astra pass 2, finding 2): thrown at the effect clock's speed, as wreck sections are (_release_section),
		# so the kill slow motion slows the plates too; _debris_speed follows later speed changes
		var spd: float = maxf(fx.anim_speed(), 0.01)
		b.set_meta("debris_spd", spd)   # the clock speed this plate's motion is at (_debris_speed)
		b.linear_velocity = (vel + d * (2.0 + fx.rng.randf() * 4.0) * fx.unit) * spd
		b.linear_velocity.y = 0.0
		b.angular_velocity = Vector3(fx.rng.randf_range(-6, 6), fx.rng.randf_range(-6, 6), fx.rng.randf_range(-6, 6)) * spd
		b.linear_damp = damp
		b.angular_damp = damp * 0.5
		# A reused plate takes this throw's leash and rim, even after the live hull is gone.
		b.set_meta("debris_piece", piece)
		b.remove_meta("leash_born")
		var anchor = st.get("anchors", {}).get(piece.get("leash", ""))
		if anchor != null: _born(b, anchor)
		b.sleeping = false
		b.visible = true
		awake[b] = fx.now
		# The ring can reuse a dissolving plate without parking it first.
		var mesh := b.get_node("mesh") as MeshInstance3D
		mesh.transparency = 0.0
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		DEBRIS.dress_plate(fx, mesh, piece, _debris_rim(piece))


# Issue 3064 (Artoo on PR 3083): a battle stage kept between encounters (issue 3055) parks its plates. Each goes back to
# hidden, asleep, below the board in the neutral plate material, and the hull maps the last battle's plates wore are
# dropped, so the next battle can never show an old plate or hold an old ship's textures.
static func park_debris(fx) -> void:
	var st: Dictionary = fx.dstate
	for id in st.get("riser_marks", {}).keys():
		_drop_riser_mark(fx, id)
	st.erase("riser_marks")
	for b in st.get("debris", []):
		if is_instance_valid(b): _park_plate(fx, b)
	st.erase("body_plate_materials")
	st["debris_awake"] = {}


static func _park_plate(fx, rb: RigidBody3D) -> void:
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO
	rb.visible = false
	if rb.is_inside_tree(): rb.global_position = Vector3(0.0, -2000.0 * fx.unit, 0.0)
	rb.sleeping = true
	rb.remove_meta("debris_piece")
	rb.remove_meta("leash_born")
	var mesh := rb.get_node_or_null("mesh") as MeshInstance3D
	if mesh != null:
		mesh.material_override = fx.dstate.get("debris_mat")
		mesh.transparency = 0.0
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mesh.remove_meta("debris_finish")
		STAGE_IN.clear_visible_layer(mesh, RENDER_LOOK.FRONT_LAYER | RENDER_LOOK.RIM_LAYER | RENDER_LOOK.RIM_SOFT_LAYER)


# Issue 4135: the plates one death threw that are still out, by its generation (never by ship id: a ship that rose and
# died again throws its own).
static func _plates_of(fx, gen: int) -> Array:
	var out: Array = []
	for b in fx.dstate.get("debris", []):
		if is_instance_valid(b) and b.visible and int(b.get_meta("debris_piece", {}).get("gen", -1)) == gen: out.append(b)
	return out


static func _remember_woken_plate(fx, b) -> void:
	if not _moving_plate(b) or not fx.dstate.has("debris_awake"): return
	var awake: Dictionary = fx.dstate["debris_awake"]
	if awake.has(b): return
	awake[b] = fx.now - (DEBRIS_REST_S - DEBRIS_WOKEN_S)
	b.set_meta("debris_spd", maxf(fx.anim_speed(), 0.01))   # knocked at today's clock (_debris_speed)


# Issue 1237: the plates still flying. Past DEBRIS_FREE_S a plate takes the settle damping (or keeps a stronger one it was
# thrown with); once Jolt has put it to sleep it leaves the list, and at DEBRIS_REST_S it is stopped and put to sleep. A
# hull or wreck section that knocks a sleeping plate wakes it in Jolt; it is back at rest DEBRIS_WOKEN_S later.
static func _settle_debris(fx) -> void:
	var awake: Dictionary = fx.dstate.get("debris_awake", {})
	# A Jolt wake is signalled. A slower scan also catches state changes set directly, which do not emit that signal.
	if fx.now >= float(fx.dstate.get("debris_scan", -INF)):
		fx.dstate["debris_scan"] = fx.now + 0.25
		fx.dstate["debris_awake"] = awake
		for b in fx.dstate.get("debris", []):
			_remember_woken_plate(fx, b)
	if awake.is_empty(): return
	var done: Array = []
	for b in awake:
		if not is_instance_valid(b) or b.freeze or not b.visible:
			done.append(b)
			continue
		var age: float = fx.now - float(awake[b])
		if age < DEBRIS_FREE_S: continue
		var rb := b as RigidBody3D
		if rb.linear_damp < DEBRIS_SETTLE_DAMP:
			rb.linear_damp = DEBRIS_SETTLE_DAMP
			rb.angular_damp = DEBRIS_SETTLE_ADAMP
		if age >= DEBRIS_REST_S:
			rb.linear_velocity = Vector3.ZERO
			rb.angular_velocity = Vector3.ZERO
			rb.sleeping = true
			done.append(b)
		elif rb.sleeping:
			done.append(b)
	for b in done: awake.erase(b)


# Issue 1466 (Astra pass 2, finding 2): a plate in flight keeps pace with the effect clock, as wreck sections do in update():
# when the clock slows for a kill (or eases back), its speed and spin change by the same ratio. Only the plates in flight.
# Each plate keeps the clock speed its motion is at (debris_spd), so one thrown on a speed-change step at the new speed
# is not scaled a second time (Artoo on PR 1476); a plate a hull knocked awake starts at the speed it was knocked at.
static func _debris_speed(fx) -> void:
	var speed: float = maxf(fx.anim_speed(), 0.01)
	# Most frames the clock holds still: every plate thrown or knocked since stored this same speed, so nothing to do
	# (PC run 3 on 1a8daa75: the per-plate pass every frame cost about 0.07 ms on the 20-kill fleet probe)
	var last: float = float(fx.dstate.get("debris_speed", -1.0))
	fx.dstate["debris_speed"] = speed
	if absf(speed - last) < 1e-6: return
	for b in fx.dstate.get("debris_awake", {}):
		if not _moving_plate(b): continue
		var rb := b as RigidBody3D
		var was: float = float(rb.get_meta("debris_spd", speed))
		rb.set_meta("debris_spd", speed)
		if absf(speed - was) < 1e-6: continue
		rb.linear_velocity *= speed / was
		rb.angular_velocity *= speed / was


# The plates Jolt is still moving (the frame-time check's count; 0 once every plate has come to rest).
static func debris_awake(fx) -> int:
	var n := 0
	for b in fx.dstate.get("debris", []):
		if is_instance_valid(b) and not (b as RigidBody3D).sleeping: n += 1
	return n


# A convex collider Jolt can always build (G2 bot runs: a 900-point hull failed and logged an error). The point cloud is
# cleaned (no NaN or infinite points), cut down to the extreme points along 50 fixed directions (at most 50 points, the
# hull's shape kept), and checked for flat or tiny input; anything degenerate gets its (thickened) bounding box instead.
const _HULL_DIRS := 50
static var _dirs: PackedVector3Array = PackedVector3Array()


# F3 perf: each piece's centre and its collider points (at most _HULL_DIRS extreme points), worked out on the cut's
# worker thread; the break-up used to do this in GDScript on the main thread for every vertex of every piece.
static func _piece_hulls(pieces: Array, abort: CutAbort = null) -> void:
	for pc: Dictionary in pieces:
		if not is_same(abort, null) and abort.cancelled():
			return
		var pts: PackedVector3Array = pc["pts"]
		var cen := Vector3.ZERO
		for p in pts:
			cen += p
		cen /= maxf(float(pts.size()), 1.0)
		pc["cen"] = cen
		var hp := _extreme_points(pts)
		for i in hp.size():
			hp[i] -= cen
		pc["hull"] = hp
		var tr := Time.get_ticks_usec()
		pc["reach"] = _piece_reach(pc, abort)
		pc["reach_usec"] = Time.get_ticks_usec() - tr   # issue 1395: the worker's share, printed by fx/test/death_cost_check.gd


# Issue 1395 (Neon F9): the piece's reach for the leash (see _measure_reach), worked out here on the cut's worker from
# the very vertex arrays its mesh is built from, so the wreck's draw-in reads no faces on the main thread. The middle is
# the middle of the mesh's box (every surface and the cap), the reach the farthest vertex from it on the board plane.
static func _piece_reach(pc: Dictionary, abort: CutAbort = null) -> float:
	var lists: Array = []
	var surfs: Array = pc["surfs"]
	for sd: Dictionary in surfs:
		var s_arr: Array = sd["arrays"]
		var v: Variant = s_arr[Mesh.ARRAY_VERTEX]
		if v is PackedVector3Array:
			var pv: PackedVector3Array = v
			if not pv.is_empty(): lists.append(pv)
	if pc.has("cap"):
		var cap_arr: Array = pc["cap"]
		var v: Variant = cap_arr[Mesh.ARRAY_VERTEX]
		if v is PackedVector3Array:
			var pv: PackedVector3Array = v
			if not pv.is_empty(): lists.append(pv)
	if lists.is_empty(): return -1.0
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for verts: PackedVector3Array in lists:
		for i in verts.size():
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return -1.0
			var v := verts[i]
			lo = lo.min(v)
			hi = hi.max(v)
	var mid := (lo + hi) * 0.5
	var far := 0.0
	for verts: PackedVector3Array in lists:
		for i in verts.size():
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return -1.0
			var v := verts[i]
			far = maxf(far, (v.x - mid.x) * (v.x - mid.x) + (v.z - mid.z) * (v.z - mid.z))
	return sqrt(far)


static func _init_dirs() -> void:
	if not _dirs.is_empty():
		return
	# Fibonacci sphere: evenly spread directions
	var d := PackedVector3Array()
	for i in _HULL_DIRS:
		var y := 1.0 - 2.0 * (float(i) + 0.5) / _HULL_DIRS
		var rr := sqrt(maxf(0.0, 1.0 - y * y))
		var a := float(i) * 2.399963
		d.append(Vector3(cos(a) * rr, y, sin(a) * rr))
	_dirs = d


# The finite points of src that are extreme along any of the fixed directions (thread-safe once _init_dirs has run).
static func _extreme_points(src: PackedVector3Array) -> PackedVector3Array:
	var pts := PackedVector3Array()
	for p in src:
		if is_finite(p.x) and is_finite(p.y) and is_finite(p.z):
			pts.append(p)
	if pts.size() <= 4:
		return pts
	var keep := {}
	for d in _dirs:
		var bi := 0
		var bd := -INF
		for i in pts.size():
			var k := pts[i].dot(d)
			if k > bd:
				bd = k
				bi = i
		keep[bi] = true
	var out := PackedVector3Array()
	for i: int in keep:
		out.append(pts[i])
	return out


static func safe_convex(src: PackedVector3Array) -> Shape3D:
	_init_dirs()
	var out := _extreme_points(src)
	if out.is_empty():
		var b0 := BoxShape3D.new()
		b0.size = Vector3.ONE * 0.1
		return b0
	var lo := out[0]
	var hi := out[0]
	for p in out:
		lo = lo.min(p)
		hi = hi.max(p)
	var ext := hi - lo
	var size := maxf(ext.x, maxf(ext.y, ext.z))
	# degenerate (a point, a line or a flat sheet): a box from the bounds, never thinner than 2% of the largest side
	var flat := out.size() < 4 or size < 1e-4
	if not flat:
		var a0 := out[0]
		var a1 := a0
		for p in out:
			if p.distance_squared_to(a0) > a1.distance_squared_to(a0):
				a1 = p
		var ax := (a1 - a0).normalized()
		var a2 := a0
		var bd2 := 0.0
		for p in out:
			var w := p - a0
			var dl := (w - ax * w.dot(ax)).length_squared()
			if dl > bd2:
				bd2 = dl
				a2 = p
		var nrm := (a1 - a0).cross(a2 - a0)
		if nrm.length_squared() < 1e-12 or sqrt(bd2) < size * 0.01:
			flat = true
		else:
			nrm = nrm.normalized()
			var off := 0.0
			for p in out:
				off = maxf(off, absf((p - a0).dot(nrm)))
			flat = off < size * 0.01
	if flat:
		# the bounds as an eight-corner hull, so it sits where the points are (a BoxShape3D is centred on the origin)
		var t := (ext.max(Vector3.ONE * maxf(size * 0.02, 0.05)) - ext) * 0.5
		var l2 := lo - t
		var h2 := hi + t
		var bx := ConvexPolygonShape3D.new()
		bx.points = PackedVector3Array([Vector3(l2.x, l2.y, l2.z), Vector3(h2.x, l2.y, l2.z), Vector3(l2.x, h2.y, l2.z), Vector3(h2.x, h2.y, l2.z),
			Vector3(l2.x, l2.y, h2.z), Vector3(h2.x, l2.y, h2.z), Vector3(l2.x, h2.y, h2.z), Vector3(h2.x, h2.y, h2.z)])
		return bx
	var cs := ConvexPolygonShape3D.new()
	cs.points = out
	return cs


# One convex collider per live ship (from its visible hull samples) riding the root, so debris bounces off hulls.
static func add_collider(fx, s) -> void:
	if not bool(fx.dstate.get("physics_on", false)) or s.hull.sp.size() < 8:
		return
	var shape: Shape3D = safe_convex(s.hull.sp)
	var body = AnimatableBody3D.new()
	body.name = "fx_collider"
	body.sync_to_physics = false
	body.collision_layer = HULL_LAYER
	body.collision_mask = 0
	body.physics_material_override = fx.dstate["bounce"]
	var cs = CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	body.set_meta("fx_reach", body_reach(body))
	body.add_to_group(HULL_GROUP)   # issue 1466: fx._gate_physics wakes the space when this hull moves near debris
	s.root.add_child(body)
	s.set_meta("collider", body)


# How far a body's colliders reach from its origin (fx._gate_physics, issue 1466): the farthest hull point, else the box.
static func body_reach(body: Node) -> float:
	var r := 0.0
	for ch in body.get_children():
		var cs := ch as CollisionShape3D
		if cs == null or cs.shape == null: continue
		var k: float = cs.transform.basis.get_scale().x
		var o: float = cs.transform.origin.length()
		if cs.shape is ConvexPolygonShape3D:
			for v in (cs.shape as ConvexPolygonShape3D).points: r = maxf(r, o + v.length() * k)
		elif cs.shape is BoxShape3D:
			r = maxf(r, o + (cs.shape as BoxShape3D).size.length() * 0.5 * k)
		elif cs.shape is SphereShape3D:
			r = maxf(r, o + (cs.shape as SphereShape3D).radius * k)
		else:
			r = maxf(r, o + 1.0)
	return r


# ---------------------------------------------------------------- cutting the hull (worker thread)

# Seeds along the length (ship frame); cut: two pieces either side of a slanted plane.
static func seeds_for(s, cause: String, r: RandomNumberGenerator) -> PackedVector3Array:
	var h = s.hull
	var n = [1, 2, 3, 4, 5][clampi(s.weight, 0, 4)]
	if cause == "rupture":
		n = maxi(4, s.weight + 2)
	if cause == "big" or cause == "ram" or cause == "flay":   # a ram kill is the rules' "big" (Fable audit of PR 1666)
		n = mini(n + 1, 7)
	if cause == "melt" or cause == "dark":
		n = maxi(2, n - 1)
	if not s.death_big and s.faction != "chorus": n = clampi(n, 2, 4)
	var out = PackedVector3Array()
	if cause == "cut":
		var count: int = int(s.get_meta("death_cut_count", 2)) + 1
		var axis := Vector3(1.0, r.randf_range(-0.12, 0.12), r.randf_range(-0.15, 0.15))
		for i in count:
			out.append(h.c + axis * ((float(i) + 0.5) / count - 0.5) * h.L)
		return out
	for i in n:
		var u = (i + 0.5) / n + (r.randf() - 0.5) * 0.5 / n
		out.append(Vector3(h.box.position.x + u * h.L, h.c.y + (r.randf() - 0.5) * h.H * 0.6, h.c.z + (r.randf() - 0.5) * h.W * 0.6))
	return out


# ---------------------------------------------------------------- issue 484: blown apart, not sliced
# Owner, Nov 11: "the wreckage comes out looking too clean at the end. It's like straight lines and even halves." The
# old cut gave each triangle to its nearest seed, so a cruiser broke on one flat plane square to its length into two
# near-equal halves that would fit back together. The fracture plan below replaces that for big hulls:
# - uneven pieces: a cruiser parts about a third from one end, a capital into roughly a half, a third and a fifth, in a
#   per-ship order (seeded by the ship's id, so a replay breaks the same way);
# - no straight line: each break is tilted well off square (yaw and pitch), kinked into a V across the beam (two planes
#   meeting at an angle) and torn by a sum of waves (teeth about a twentieth of the length deep);
# - a bite: where the core goes off (on the break, on the side last hit), an ellipsoid of hull, its rim torn by waves,
#   is cut out as four to six separate fragments that the core flash throws out tumbling;
# - chips: a few small wedges along each break, thrown out with the bite.
# Everything is a plain function of a point, so the worker labels each triangle by its centre. On an older hull that is
# all (no triangle splitting: the raggedness comes from the waves and the hull's own triangles); on an authored hull
# (issue 600) the triangles across a tear are split along it first (_refine), and the tear follows the seams' paths.

# A few random plane waves: [direction * wave number, phase, amplitude]. Mostly across the hull (small x part), so the
# teeth run along the break.
static func _waves(r: RandomNumberGenerator, L: float, amp: float, count: int, lam_frac := 0.16) -> Array:
	var out: Array = []
	var lam := L * lam_frac
	var a := amp
	for i in count:
		var d := Vector3(r.randf_range(-0.35, 0.35), r.randf_range(-1.0, 1.0), r.randf_range(-1.0, 1.0)).normalized()
		out.append([d * (TAU / maxf(lam, 0.0001)), r.randf() * TAU, a])
		lam *= 0.5
		a *= 0.55
	return out


static func _wave_sum(waves: Array, q: Vector3) -> float:
	var v := 0.0
	for w: Array in waves:
		v += sin((w[0] as Vector3).dot(q) + float(w[1])) * float(w[2])
	return v


# The signed distance (roughly) to one break: positive on its +x side.
static func _break_f(b: Dictionary, q: Vector3) -> float:
	if b.has("path"):
		# far from the path its waves (at most 0.022 of the length) cannot change the side: skip them
		if q.x < float(b["xmin"]) - float(b["near"]): return q.x - float(b["xmin"])
		if q.x > float(b["xmax"]) + float(b["near"]): return q.x - float(b["xmax"])
		# the waves tear the plating raggedly in side view near the flanks and in plan over the deck, and the insides with
		# it: the height only counts near the flanks (s near 1), so a deck tears where the plating above it tears
		var s := clampf(absf(q.z - float(b["cz"])) / float(b["hw"]), 0.0, 1.0)
		s *= s
		var qw := Vector3(q.x, float(b["cy"]) + (q.y - float(b["cy"])) * s * s, q.z)
		var waves: Array = b["waves"]
		return _path_f(b, q) + _wave_sum(waves, qw)
	var b_at: Vector3 = b["at"]
	var b_n: Vector3 = b["n"]
	var b_side: Vector3 = b["side"]
	var waves: Array = b["waves"]
	var d: Vector3 = q - b_at
	if b.has("cy"):
		# issue 2429: a crosswise joint with no authored path (an added breakup joint) tears the same way, so a liner or a room
		# wall right under the plating stays with the plating over it (the raw height in the waves parted them: V16_37's
		# added joint left 32 inside triangles outside their piece)
		var s := clampf(absf(q.z - float(b["cz"])) / float(b["hw"]), 0.0, 1.0)
		s *= s
		var qw := Vector3(q.x, float(b["cy"]) + (q.y - float(b["cy"])) * s * s, q.z)
		return d.dot(b_n) - float(b["k"]) * absf(d.dot(b_side) - float(b["zk"])) + _wave_sum(waves, qw)
	return d.dot(b_n) - float(b["k"]) * absf(d.dot(b_side) - float(b["zk"])) + _wave_sum(waves, q)


# Issue 600 (R226, RULEBOOK 5.17): a seam's authored plan path, read from the export (its one home, R225). The path runs
# across the beam as (x, z) points from -z to +z and on past both ends at its end x; the sign comes from how many times a
# line from the point toward +x crosses it (even: the +x side), the size from the nearest crossing along x, or the
# nearest path segment when the point is close. Far from the path only the side matters, so it answers from its x range.
static func _path_f(b: Dictionary, q: Vector3) -> float:
	var near: float = b["near"]
	if q.x < float(b["xmin"]) - near: return q.x - float(b["xmin"])
	if q.x > float(b["xmax"]) + near: return q.x - float(b["xmax"])
	var pp: PackedVector2Array = b["path"]
	var n := pp.size()
	var crossings := 0
	var hx := INF
	# the two ends run on along z at their own x
	if q.z < pp[0].y:
		hx = absf(pp[0].x - q.x)
		if pp[0].x > q.x: crossings += 1
	if q.z >= pp[n - 1].y:
		hx = minf(hx, absf(pp[n - 1].x - q.x))
		if pp[n - 1].x > q.x: crossings += 1
	for i in n - 1:
		var a := pp[i]
		var c := pp[i + 1]
		if (a.y > q.z) == (c.y > q.z): continue
		var xi := a.x + (q.z - a.y) * (c.x - a.x) / (c.y - a.y)
		hx = minf(hx, absf(xi - q.x))
		if xi > q.x: crossings += 1
	var d := hx
	if d < near:
		var p2 := Vector2(q.x, q.z)
		if q.z < pp[0].y: d = minf(d, p2.distance_to(pp[0]))
		if q.z > pp[n - 1].y: d = minf(d, p2.distance_to(pp[n - 1]))
		for i in n - 1:
			d = minf(d, p2.distance_to(Geometry2D.get_closest_point_to_segment(p2, pp[i], pp[i + 1])))
	return -d if crossings % 2 == 1 else d


# The x of a seam at a point across the beam: on its path where it has one (the nearest crossing to `at`), else its plane.
static func _break_x(b: Dictionary, z: float) -> float:
	if not b.has("path"): return float((b["at"] as Vector3).x)
	var pp: PackedVector2Array = b["path"]
	if z <= pp[0].y: return pp[0].x
	if z >= pp[pp.size() - 1].y: return pp[pp.size() - 1].x
	var best := float((b["at"] as Vector3).x)
	var bd := INF
	for i in pp.size() - 1:
		var a := pp[i]
		var c := pp[i + 1]
		if (a.y > z) == (c.y > z): continue
		var xi := a.x + (z - a.y) * (c.x - a.x) / (c.y - a.y)
		if absf(xi - float((b["at"] as Vector3).x)) < bd:
			bd = absf(xi - float((b["at"] as Vector3).x))
			best = xi
	return best


# Issue 600 (R226): the machine (gun, turret ring, engine, claw, mast...) whose box from the export holds a point, or -1.
# Where boxes overlap, the one whose centre is nearest in its own size wins.
static func _machine_at(plan: Dictionary, q: Vector3) -> int:
	var mach: Dictionary = plan.get("mach", {})
	if mach.is_empty() or not (mach["all"] as AABB).has_point(q): return -1
	var bins: Array = mach["bins"]
	var bi := int(floor((q.x - float(mach["x0"])) / float(mach["bw"])))
	if bi < 0 or bi >= bins.size(): return -1
	var boxes: Array = mach["boxes"]
	var best := -1
	var bd := INF
	for k in (bins[bi] as PackedInt32Array):
		var bb: AABB = boxes[k]
		if not bb.has_point(q): continue
		var d := (q - bb.get_center()).abs() / (bb.size * 0.5).max(Vector3.ONE * 1e-6)
		var dn := maxf(d.x, maxf(d.y, d.z))
		if dn < bd:
			bd = dn
			best = k
	return best


# The piece a point goes to: a machine's own piece wherever its box holds the point (it never tears), else the plan.
static func _piece_at(plan: Dictionary, q: Vector3) -> int:
	var m := _machine_at(plan, q)
	if m >= 0:
		var mach: Dictionary = plan["mach"]
		var mach_piece: PackedInt32Array = mach["piece"]
		return int(mach_piece[m])
	return _plan_assign(plan, q)


# The main piece a point belongs to (0 at the hull's low x end), ignoring the bite and the chips.
static func _plan_main(plan: Dictionary, q: Vector3) -> int:
	var i := 0
	var breaks: Array = plan["breaks"]
	for b: Dictionary in breaks:
		if b.has("parent"): continue
		if _break_f(b, q) > 0.0: i += 1
	for b: Dictionary in breaks:
		if b.has("parent") and i == int(b["parent"]) and _break_f(b, q) > 0.0: i = int(b["piece"])
	return i


# The piece a triangle centre belongs to: a bite fragment, a chip, or a main piece.
static func _plan_assign(plan: Dictionary, q: Vector3) -> int:
	var bite: Dictionary = plan["bite"]
	if not bite.is_empty():
		var bite_c: Vector3 = bite["c"]
		var bite_waves: Array = bite["waves"]
		var d: Vector3 = q - bite_c
		var e := Vector2(d.x / float(bite["rx"]), Vector2(d.y, d.z).length() / float(bite["ry"])).length_squared()
		if bite.has("drill"):
			# issue 600: on an authored hull the bite is a short shaft into the hull from the hit side, so the plating, its
			# liner and the decks under it go together (an ellipsoid took the plating and left the liner over the hole)
			var out: Vector3 = bite["out"]
			var tdep := d.dot(out)
			var dp := d - out * tdep
			e = Vector2(dp.x / float(bite["rx"]), Vector2(dp.y, dp.z).length() / float(bite["ry"])).length_squared()
			if tdep < -float(bite["drill"]): e = INF
			elif e < 1.35 and e + _wave_sum(bite_waves, bite_c + dp) < 1.0: e = -1.0   # walls along the shaft
			else: e = INF
		if e < 1.35 and e + _wave_sum(bite_waves, q) < 1.0:   # the two waves add at most 0.34
			var subs: PackedVector3Array = bite["subs"]
			var best := 0
			var bd := INF
			for j in subs.size():
				var dd := q.distance_squared_to(subs[j])
				if dd < bd:
					bd = dd
					best = j
			return int(bite["first"]) + best
	var chips: Dictionary = plan["chips"]
	var breaks: Array = plan["breaks"]
	var main := 0
	for bi in breaks.size():
		var br: Dictionary = breaks[bi]
		var f := _break_f(br, q)
		if f > 0.0 and not br.has("parent"): main += 1
		if not chips.is_empty() and absf(f) < float(chips["band"]):
			var seeds: PackedVector3Array = chips["seeds"]
			var best := -1
			var bd := INF
			for j in range(bi * int(chips["per"]), (bi + 1) * int(chips["per"])):
				var dd := q.distance_squared_to(seeds[j])
				if dd < bd:
					bd = dd
					best = j
			if best >= 0 and bd < float(chips["reach"]) * float(chips["reach"]): return int(chips["first"]) + best
	if bool(plan.get("authored", false)):
		for b: Dictionary in breaks:
			if b.has("parent") and main == int(b["parent"]) and _break_f(b, q) > 0.0: main = int(b["piece"])
	return main


static func fracture_plan(fx, s, r: RandomNumberGenerator) -> Dictionary:
	var h = s.hull
	var L: float = h.L
	var W: float = maxf(h.W, L * 0.06)
	var H: float = maxf(h.H, L * 0.04)
	var x0: float = h.box.position.x
	var capital: bool = s.death_tier == "capital" or int(s.get_meta("death_cut_count", 1)) >= 2
	# 1. uneven pieces, in order along x
	var sizes: Array = []
	# issue 1077 (prototype): Ryan on pass 5, one crack: a strained death breaks once, so a capital splits in two like a cruiser
	var story: bool = fx != null and "death_story" in fx and fx.death_story
	if capital and not story:
		sizes = [0.50 + r.randf_range(-0.02, 0.02), 0.30 + r.randf_range(-0.02, 0.02)]
		sizes.append(1.0 - float(sizes[0]) - float(sizes[1]))
		for i in range(sizes.size() - 1, 0, -1):
			var j := r.randi_range(0, i)
			var t = sizes[i]
			sizes[i] = sizes[j]
			sizes[j] = t
	else:
		var small := r.randf_range(0.31, 0.37)
		sizes = [small, 1.0 - small] if r.randf() < 0.5 else [1.0 - small, small]
	var seam_data = h.get("seams")
	var authored: Array = seam_data if seam_data is Array else []
	var transverse: Array = authored.filter(func(b): return not b.has("span"))
	transverse.sort_custom(func(a, b): return a["at"].x < b["at"].x)
	# Issue 461 (carried from 484): a lance kill cuts clean on the beam's own line (deaths_and_hits.md, "What killed it":
	# the tear is the cut, two clean halves). The beam's point and direction (hull space) are set by _lance_recut on the
	# death frame; the break nearest the beam lies on it, square-ish to the beam, with no kink and almost no teeth.
	var lance = s.get_meta("lance_line", [])
	var lance_on: bool = lance is Array and lance.size() >= 2
	var primary_b := 0
	var breakup_ok := false
	# only a big metal hull breaks up (audit: a small hull's pop and a Chorus rupture keep one crack); a lance cuts in two
	var big_metal: bool = story and not lance_on and s.death_big and s.faction != "chorus"
	if story and (transverse.size() > 1 or big_metal):
		# one crack: on a lance kill, the joint nearest the beam (issue 1385: the recut then picks the crack, rather than
		# being thrown away). Issue 1236 round 4 (Ryan, Nov 23: "every ship is breaking at the same spot"): otherwise the
		# joint nearest where the hull was last hit, or a per-ship pick when it has not been hit, no longer always the
		# joint nearest the core.
		var near: Vector3 = lance[0] if lance_on else _crack_near(s, x0, L, r, h.c.z)
		if big_metal:
			# and a second joint, so the wreck can break in three (Ryan's "break up a bit more into 3 pieces"). Whether it
			# parts at the death, a beat later or never is the death's breakup (_pick_breakup).
			var pick: Array = _breakup_joints(s, transverse, near, x0, L)
			if not pick.is_empty():
				transverse = [pick[0], pick[1]]
				primary_b = transverse.find(pick[2])
				breakup_ok = true
		if not breakup_ok and transverse.size() > 1:
			var keep = transverse[0]
			for t in transverse:
				if _joint_gap(t, near) < _joint_gap(keep, near): keep = t
			transverse = [keep]
			primary_b = 0
	if not transverse.is_empty():
		sizes.clear()
		var prev := x0
		for b in transverse:
			sizes.append((float(b["at"].x) - prev) / L)
			prev = b["at"].x
		sizes.append((x0 + L - prev) / L)
	# the side that was hit (the bite and the scorch sit there); with no recent hit, a per-ship side
	var zs := 1.0 if r.randf() < 0.5 else -1.0
	var last = s.get_meta("last_hit", [])
	if last is Array and last.size() >= 3 and fx.now - float(last[2]) < 6.0:
		var lz: float = ((last[0] as Vector3) - h.c).z
		if absf(lz) > W * 0.05: zs = signf(lz)
	var lance_b := -1
	if lance_on:
		var lx: float = ((lance[0] as Vector3).x - x0) / L
		if not transverse.is_empty():
			# issue 1385 (Neon, PR 1383 F5): an authored hull breaks only on its joints (RULEBOOK 5.17: a machine never
			# crosses a seam), so the beam picks the joint nearest it and the tear there runs clean: the seam's own plane
			# and path, with the lance's fine teeth. The pieces keep the joints' sizes.
			var bd := INF
			for i in transverse.size():
				var tx: float = (float(transverse[i]["at"].x) - x0) / L
				if absf(tx - lx) < bd:
					bd = absf(tx - lx)
					lance_b = i
		elif sizes.size() == 2:
			var lu := clampf(lx, 0.3, 0.7)
			sizes = [lu, 1.0 - lu]
			lance_b = 0
		else:
			var acc := 0.0
			var bd := INF
			for i in sizes.size() - 1:
				acc += float(sizes[i])
				if absf(acc - lx) < bd:
					bd = absf(acc - lx)
					lance_b = i
	# 2. the breaks: tilted, kinked, torn
	var small_bay: bool = _small_open_bay(s)
	var breaks: Array = []
	var u := 0.0
	var seeds := PackedVector3Array()
	for i in sizes.size():
		seeds.append(Vector3(x0 + (u + float(sizes[i]) * 0.5) * L, h.c.y, h.c.z))
		u += float(sizes[i])
		if i == sizes.size() - 1: break
		var room: float = 0.45 * minf(float(sizes[i]), float(sizes[i + 1])) * L
		var yaw := deg_to_rad(r.randf_range(20.0, 34.0)) * (1.0 if r.randf() < 0.5 else -1.0)
		var pitch := deg_to_rad(r.randf_range(10.0, 22.0)) * (1.0 if r.randf() < 0.5 else -1.0)
		var k := r.randf_range(0.45, 0.8) * (1.0 if r.randf() < 0.5 else -1.0)
		var amp := L * 0.03
		if i == lance_b:
			# the plane holds the beam's line: its normal is across the beam, kept within 34 degrees of square to the hull
			var pn: Vector3 = (lance[1] as Vector3).cross(Vector3.UP)
			pn = pn.normalized() if pn.length() > 0.05 else Vector3.RIGHT
			if pn.x < 0.0: pn = -pn
			yaw = clampf(atan2(pn.z, pn.x), -deg_to_rad(34.0), deg_to_rad(34.0))
			pitch = 0.0
			k = 0.0
			amp = L * 0.004
		# keep each break inside its two pieces: the tilt, the kink and the teeth together reach at most `room`
		var reach: float = absf(tan(yaw)) * W * 0.5 + absf(tan(pitch)) * H * 0.5 + absf(k) * W * 0.5 + amp * 1.6
		var fit := minf(1.0, room / maxf(reach, 0.0001))
		yaw = atan(tan(yaw) * fit)
		pitch = atan(tan(pitch) * fit)
		k *= fit
		amp *= maxf(fit, 0.5)
		var n := Vector3(cos(yaw), 0.0, sin(yaw)).rotated(Vector3(-sin(yaw), 0.0, cos(yaw)), pitch).normalized()
		var side := Vector3(-n.z, 0.0, n.x).normalized()
		var zk := r.randf_range(-0.25, 0.25) * W
		# the V kink moves the break's mean line along the hull by k times the mean distance from its crease; move the
		# break back by that much so the pieces keep their planned sizes
		var mean_off := k * (W * 0.25 + zk * zk / W) / maxf(n.x, 0.2)
		breaks.append({"at": Vector3(x0 + u * L - mean_off, h.c.y, h.c.z), "n": n, "side": side,
			"zk": zk, "k": k, "waves": _waves(r, L, amp, 3)})
		if not transverse.is_empty():
			# Authored joints are weaknesses, with an irregular tear close to the authored plane. An added joint
			# (_breakup_joints) is a plain plane turned a little, kept clear of the machines by its own margin.
			breaks[-1]["at"] = transverse[i]["at"]
			breaks[-1]["n"] = transverse[i]["n"]
			breaks[-1]["k"] = k * 0.25
			breaks[-1]["waves"] = _waves(r, L, L * (0.004 if i == lance_b else 0.012), 3)
			if s.faction == "chorus" and i != lance_b:
				# Issue 3019: a Chorus split tears through grown tissue, not along a machined seam plane: deeper waves
				# break the flat-plane look of the split edges. Run 7: the waves are twice as long, so the tear is as
				# deep but no steeper than a plain joint's (each octave's slope is amp * TAU / wavelength). The run 1
				# fine fourth octave was four times as steep: a liner a few hundredths of the length inside the
				# plating landed on the other side of the tear (death seam check: B21_11 1, B20_11 6, B22_11 18).
				breaks[-1]["waves"] = _waves(r, L, L * 0.022, 3, 0.32)
			breaks[-1]["cy"] = h.c.y
			breaks[-1]["cz"] = h.c.z
			breaks[-1]["hw"] = W * 0.5
			if small_bay and i != lance_b and _straight_seam(transverse[i], L):
				# Issue 4103, widened by 4122 to every metal, glass and obsidian escort: a small open-bay hull whose
				# crosswise seam sits in a straight modular collar (Meridian's H7_23 and H8_23 wander 0.009 to 0.016 L)
				# would open along a clean line. Break out of the collar with a bounded diagonal yaw, V-kink, and
				# 3-octave jagged waves while keeping every piece intact.
				var s_yaw: float = clampf(yaw * 0.72, -deg_to_rad(24.0), deg_to_rad(24.0))
				var s_k: float = clampf(k * 0.55, -0.45, 0.45)
				var s_amp: float = L * 0.032
				var s_reach: float = absf(tan(s_yaw)) * W * 0.5 + absf(s_k) * W * 0.5 + s_amp * 1.85
				var s_fit: float = minf(1.0, room / maxf(s_reach, 0.0001))
				s_yaw = atan(tan(s_yaw) * s_fit)
				s_k *= s_fit
				s_amp *= maxf(s_fit, 0.65)
				var sn := Vector3(cos(s_yaw), 0.0, sin(s_yaw)).normalized()
				var s_side := Vector3(-sn.z, 0.0, sn.x).normalized()
				var s_off: float = clampf(s_k * (W * 0.25 + zk * zk / W) / maxf(sn.x, 0.2), -room * 0.25, room * 0.25)
				var base_at: Vector3 = transverse[i]["at"]
				breaks[-1]["at"] = Vector3(base_at.x - s_off, h.c.y, h.c.z)
				breaks[-1]["n"] = sn
				breaks[-1]["side"] = s_side
				breaks[-1]["zk"] = zk
				breaks[-1]["k"] = s_k
				breaks[-1]["waves"] = _waves(r, L, s_amp, 3, 0.22)
				if s.death_tier == "destroyer":
					breaks[-1]["skew_end_cap"] = true
					breaks[-1]["seam_x"] = base_at.x
			elif transverse[i].has("path"):
				# issue 600 (R226): the tear follows the seam's authored plan path (it kinks round the machines), torn by the
				# waves; the path is the kink, so no extra V
				var pp: PackedVector2Array = transverse[i]["path"]
				var xs := pp[0].x
				var xl := pp[0].x
				for q in pp:
					xs = minf(xs, q.x)
					xl = maxf(xl, q.x)
				breaks[-1]["path"] = pp
				breaks[-1]["xmin"] = xs
				breaks[-1]["xmax"] = xl
				breaks[-1]["near"] = L * 0.06
				breaks[-1]["cy"] = h.c.y
				breaks[-1]["cz"] = h.c.z
				breaks[-1]["hw"] = maxf(maxf(absf(pp[0].y - h.c.z), absf(pp[pp.size() - 1].y - h.c.z)), W * 0.1)
				breaks[-1]["k"] = 0.0
				breaks[-1]["at"] = Vector3(_break_x(breaks[-1], h.c.z), h.c.y, h.c.z)
	for b in authored:
		if not b.has("span"): continue
		# one crack (issue 1077): a strained death keeps no lengthwise joint either. A lengthwise break's plane splits its
		# whole parent piece, and once a crosswise joint is dropped that parent runs past the joint's own span, so the plane
		# would cut plating and insides where no joint was built (S8 and S9: insides outside their piece's hull)
		if story: continue
		var parent := 0
		var mid: float = (float(b["span"][0]) + float(b["span"][1])) * 0.5
		for t in transverse:
			if mid > float(t["at"].x): parent += 1
		var piece := seeds.size()
		var normal: Vector3 = b["n"]
		var at: Vector3 = b["at"]
		at.x = mid
		seeds[parent] = seeds[parent] - normal * H * 0.2
		seeds.append(Vector3(mid, h.c.y, h.c.z) + normal * H * 0.2)
		sizes.append(float(sizes[parent]) * 0.5)
		breaks.append({"at": at, "n": normal, "side": Vector3.FORWARD, "zk": 0.0, "k": 0.08,
			"waves": _waves(r, L, L * 0.008, 3), "parent": parent, "piece": piece})
	# 3. the bite: on the core's break (a capital: the break beside its biggest piece), on the side that was hit
	var bi := 0
	if breakup_ok:
		bi = mini(primary_b, breaks.size() - 1)   # issue 1236 round 4: the core goes off on the first crack
	elif breaks.size() > 1 and authored.is_empty():
		bi = 0 if float(sizes[0]) + float(sizes[1]) >= float(sizes[1]) + float(sizes[2]) else 1
	elif story and not authored.is_empty():
		bi = mini(primary_b, breaks.size() - 1)   # issue 1236 round 4: the core goes off on the first crack
	var rx: float = L * (0.09 if capital else (0.105 if small_bay and not lance_on else 0.12)) * (0.6 if lance_on else 1.0)
	# centred a little into the bigger of the two pieces, so the bite eats mostly into it and the small one stays small
	var bat: Vector3 = (breaks[bi]["at"] as Vector3) + Vector3.RIGHT * rx * 0.5 * (-1.0 if float(sizes[bi]) > float(sizes[bi + 1]) else 1.0)
	bat.x += _break_x(breaks[bi], h.c.z + zs * W * 0.4) - float((breaks[bi]["at"] as Vector3).x)   # on the path's hit side
	var out_dir := Vector3(0.0, 0.58, zs * 0.81).normalized() if (small_bay and not lance_on) else Vector3(0.0, 0.3, zs).normalized()
	# the bite's centre is a real hull sample: the one furthest out to the hit side near the break (bench round 3: a ray
	# toward the hull could hit a mast tip with no plating round it, and the core flash then floated off the hull)
	var bc: Vector3 = bat + Vector3(0.0, H * 0.3, zs * W * 0.4)
	var best := -INF
	for i in h.sp.size():
		var q: Vector3 = h.sp[i]
		if absf(q.x - bat.x) > rx * 0.6: continue
		var score: float = (q - bat).dot(out_dir) - absf(q.x - bat.x) * 0.5
		if score > best:
			best = score
			bc = q
	if best == -INF:
		var hit: Dictionary = h.ray(bat + out_dir * L * 2.0, -out_dir)
		bc = hit.get("p", bc)
	var ry: float = maxf(W * 0.34, H * 0.48) if (small_bay and not lance_on) else maxf(W, H) * (0.48 if capital else 0.55)
	var subs := PackedVector3Array()
	# R367 (issue 1399): Glasswright panes shear off. The layered cut keeps fewer, broader panes than the legacy shatter.
	var shatter: bool = str(dstyle(s).get("style", "")) == "shatter"
	var glass_shards := _glass_shard_death(s)
	var nsub := (4 if capital else 3) if glass_shards else ((9 if capital else 7) if shatter else (6 if capital else 4))
	for j in nsub:
		if glass_shards:
			# Keep the full bite, divided into a few broad hull panes instead of a ring of thin splinters.
			var x := lerpf(-0.68, 0.68, float(j) / float(nsub - 1))
			subs.append(bc + Vector3(x * rx, ry * r.randf_range(-0.16, 0.12), 0.0) - out_dir * ry * r.randf_range(0.12, 0.28))
		else:
			var a := TAU * (float(j) + r.randf_range(-0.3, 0.3)) / float(nsub)
			subs.append(bc + Vector3(cos(a) * rx * 0.6, 0.0, 0.0) + (Vector3(0.0, sin(a), 0.0) - out_dir * r.randf_range(0.1, 0.6)) * ry * 0.6)
	var n_main := sizes.size()
	# a torn rim, but one bite: two long waves (round 1's three waves holed a capital's deck like lace)
	var bite := {"c": bc, "rx": rx, "ry": ry, "waves": _waves(r, L, 0.22, 2), "subs": subs, "first": n_main,
		"out": out_dir}
	if not authored.is_empty():
		bite["drill"] = minf(ry * 0.72, H * 0.62) if (small_bay and not lance_on) else ry * 0.8
	# 4. chips along each break
	var per := 0 if glass_shards else (4 if shatter else 2)
	var chip_seeds := PackedVector3Array()
	for b in breaks:
		for j in per:
			var cs: Vector3 = (b["at"] as Vector3) + (b["side"] as Vector3) * W * r.randf_range(-0.5, 0.5) * (-zs if j == 0 else zs) + Vector3.UP * H * r.randf_range(-0.4, 0.4)
			if b.has("path"): cs.x = _break_x(b, cs.z)
			chip_seeds.append(cs)
	var chips := {"seeds": chip_seeds, "per": per, "band": L * 0.03, "reach": minf(maxf(W, H) * 0.25, L * 0.05), "first": n_main + nsub}
	if glass_shards: chips = {}
	# 5. scorch on the plating round the wound: the bite and both sides of each break, fading over about a hull width
	var scorch: Array = [Vector4(bc.x, bc.y, bc.z, rx + minf(W, L * 0.12) * 0.6)]
	for b in breaks:
		for side in [-1.0, 1.0]:
			var p: Vector3 = (b["at"] as Vector3) + (b["side"] as Vector3) * W * 0.3 * side + Vector3.UP * H * 0.2
			if b.has("path"): p.x = _break_x(b, p.z)
			scorch.append(Vector4(p.x, p.y, p.z, minf(W, L * 0.12) * 0.5))
	var n_frag: int = nsub + chip_seeds.size()
	if (not s.death_big and not (small_bay and not lance_on)) or s.faction == "chorus":
		# issue 1385 (Neon, PR 1383 F2, F3): only a big metal hull, or a small open-bay one (issue 4122), throws the bite
		# and the chips (_make_frags and _throw_frags at its flash). Any other authored small hull (its pop), a lance-cut
		# one or an authored Chorus hull (its rupture) never throws them, so carving them left a hole in the wreck: their
		# hull stays on the main pieces instead.
		bite = {}
		chips = {}
		n_frag = 0
	var plan := {"L": L, "seeds": seeds, "sizes": sizes, "breaks": breaks, "bite": bite, "chips": chips, "n_main": n_main,
		"n_frag": n_frag, "bite_break": bi, "scorch": scorch, "authored": not authored.is_empty(),
		"breakup": breakup_ok}
	# 6. issue 600 (R226, RULEBOOK 5.17): the machines ride whole, each with the main piece its box centre lies in. Their boxes
	# come from the export (fx_hull machines); bins along the length keep the lookup short.
	var mlist: Array = h.get("machines") if h.get("machines") is Array else []
	if not mlist.is_empty():
		var boxes: Array = []
		var mpiece := PackedInt32Array()
		var x0m := INF
		var x1m := -INF
		for m in mlist:
			var bb: AABB = (m["box"] as AABB).grow(L * 0.002)
			boxes.append(bb)
			mpiece.append(_plan_main(plan, bb.get_center()))
			x0m = minf(x0m, bb.position.x)
			x1m = maxf(x1m, bb.end.x)
		var nb := 64
		var bw := maxf((x1m - x0m) / nb, 0.0001)
		var bins: Array = []
		for i in nb:
			var row := PackedInt32Array()
			for k in boxes.size():
				var bb: AABB = boxes[k]
				if bb.end.x >= x0m + i * bw and bb.position.x <= x0m + (i + 1) * bw: row.append(k)
			bins.append(row)
		var all: AABB = boxes[0]
		for bb in boxes: all = all.merge(bb)
		plan["mach"] = {"boxes": boxes, "piece": mpiece, "bins": bins, "x0": x0m, "bw": bw, "all": all}
	return plan


# Issue 1236 round 4: where a strained hull's first crack runs. The joint nearest the hull's last hit (hull space, as
# fracture_plan reads it), or with no hit on record a per-ship point along the middle of the hull.
# Issue 1236 round 4 (WRECK5c, Nov 24: most real hulls kept two pieces; SEAMS1 read their joints): the two joints a big
# metal hull breaks on, and which of them cracks first (the one nearest the hit), as [low x, high x, first]; [] for none.
# Authored joints first, any pair leaving every piece at least BREAKUP_MIN of the length, preferring a pair with the
# joint nearest the hit. Where the authored joints cannot (too few, or too near an end: H4_11 0.13, V16_37 0.08, V15_37
# 0.83) an added plain joint stands in, never through a machine (RULEBOOK 5.17) nor beside an authored one; a hull
# with no joints at all (H9_23, V17_37, V18_51) gets two.
static func _breakup_joints(s, transverse: Array, near: Vector3, x0: float, L: float) -> Array:
	var h = s.hull
	var lo := x0 + L * BREAKUP_MIN
	var hi := x0 + L * (1.0 - BREAKUP_MIN)
	var auth: Array = transverse.filter(func(t): return float(t["at"].x) >= lo and float(t["at"].x) <= hi)
	var nearest = null
	for t in auth:
		if nearest == null or _joint_gap(t, near) < _joint_gap(nearest, near): nearest = t
	var best: Array = []
	var best_score := -INF
	for i in auth.size():
		for j in range(i + 1, auth.size()):
			var sc := _pair_score(auth[i], auth[j], nearest, near, x0, L)
			if sc > best_score:
				best_score = sc
				best = [auth[i], auth[j]]
	if best.is_empty():
		# a plain joint between the authored ones: off every machine, a tenth of the length clear of an authored joint,
		# jittered per ship so a fleet of one class does not all break alike
		var jit := (float(posmod(hash(str(s.id)), 1000)) / 1000.0 - 0.5) * 0.06
		var cands: Array = []
		var f := BREAKUP_MIN
		while f <= 1.0 - BREAKUP_MIN + 1e-4:
			var x := x0 + L * clampf(f + jit, BREAKUP_MIN, 1.0 - BREAKUP_MIN)
			var ok := true
			var clear: float = tan(deg_to_rad(SYNTH_YAW)) * maxf(h.W, L * 0.06) * 0.5 + L * 0.03
			for m in h.machines:
				var bb: AABB = m["box"]
				if x > bb.position.x - clear and x < bb.end.x + clear: ok = false
			for t in transverse:
				if absf(float(t["at"].x) - x) < L * 0.1: ok = false
			if ok:
				var yw := deg_to_rad(SYNTH_YAW) * (1.0 if posmod(hash(str(s.id)) + int(f * 40.0), 2) == 0 else -1.0)
				cands.append({"at": Vector3(x, h.c.y, h.c.z), "n": Vector3(cos(yw), 0.0, sin(yw)), "synthetic": true})
			f += 0.025
		var pool: Array = auth + cands
		for i in pool.size():
			for j in range(i + 1, pool.size()):
				if bool(pool[i].get("synthetic", false)) and bool(pool[j].get("synthetic", false)) and not auth.is_empty(): continue
				var sc := _pair_score(pool[i], pool[j], nearest, near, x0, L)
				if sc > best_score:
					best_score = sc
					best = [pool[i], pool[j]]
	if best.is_empty(): return []
	if float(best[0]["at"].x) > float(best[1]["at"].x): best = [best[1], best[0]]
	var first = best[0] if _joint_gap(best[0], near) <= _joint_gap(best[1], near) else best[1]
	return [best[0], best[1], first]


# a pair's worth: -INF when a piece would be under BREAKUP_MIN; otherwise the smallest piece, plus a bonus for holding
# the authored joint nearest the hit, less how far its own nearer joint is from the hit
static func _pair_score(a: Dictionary, b: Dictionary, nearest, near: Vector3, x0: float, L: float) -> float:
	var xa := float(a["at"].x)
	var xb := float(b["at"].x)
	if xa > xb:
		var t := xa
		xa = xb
		xb = t
	var small: float = minf(minf(xa - x0, xb - xa), x0 + L - xb)
	if small < BREAKUP_MIN * L - 1e-4: return -INF
	var sc: float = small / L
	if nearest != null and (a == nearest or b == nearest): sc += 1.0
	sc -= 0.5 * minf(_joint_gap(a, near), _joint_gap(b, near)) / L
	return sc


static func _crack_near(s, x0: float, L: float, r: RandomNumberGenerator, cz: float) -> Vector3:
	var last = s.get_meta("last_hit", [])
	if last is Array and last.size() >= 1 and last[0] is Vector3:
		return last[0]
	return Vector3(x0 + L * r.randf_range(0.25, 0.75), 0.0, cz)


# How far a hull-space point is from a joint along the length, measured on the struck side: a seam that kinks round a
# machine is read at the point's own z (Artoo on fbceb98a: at the centre line a side hit near a kink could pick the
# other joint).
static func _joint_gap(b: Dictionary, p: Vector3) -> float:
	return absf(_break_x(b, p.z) - p.x)


# Issue 461 (carried from 484: "the cut is prepared before the killing weapon is known"). A lance kill re-cuts the hull on
# the death frame along the beam's line (fracture_plan reads "lance_line"). The cut runs on a worker during the tell
# (1.38 s on a cruiser, 2.0 s on a capital, 0.72 s on a small Meridian open-bay escort). A late lance cut can fall
# back to the previous cut only if both have the same damage. Otherwise the normal bounded wait applies. Only big
# hulls and small Meridian open-bay escorts killed by a lance pay for the recut.
static func _lance_recut(fx, s) -> void:
	if not is_instance_valid(s.root):
		return
	if s.has_meta("cut_task"):
		# a damage refresh of the cut is still running (bench round 1: a damaged ship nearly always has one): leave it to
		# finish on its own and start the lance cut beside it. The split checks the damage revision of any fallback.
		var tid: int = s.get_meta("cut_task")
		if not finish_precompute(fx, s):
			s.remove_meta("cut_job")  # the detached worker still owns this result
			s.remove_meta("cut_work")
			fx.collect_death_cut(tid)
			s.remove_meta("cut_task")
	_remember_lance(fx, s)
	var small_open_bay := _small_open_bay(s)
	if small_open_bay:
		# Issue 4103: an arrival or damage-refresh cut on a small open-bay escort carries a dorsal blast bite
		# and thrown fragments. Do not keep it as cut_prev so a lance kill waits for its clean lance recut instead of
		# falling back to a blast-bitten wreck.
		s.remove_meta("cut_prev")
	if s.has_meta("cut_job"):
		var old: Dictionary = s.get_meta("cut_job")
		if old.get("out") != null and not small_open_bay:
			s.set_meta("cut_prev", old)
		s.remove_meta("cut_job")
	var t0 := Time.get_ticks_usec()
	precompute(fx, s, "cut")
	fx.notes.append("lance recut %s" % str(s.id))
	fx.pend("lance_recut", t0)


static func _remember_lance(fx, s) -> void:
	var h = s.hull
	# with no recent hit on record, a per-ship point a little off the middle (an even split reads as sliced, Ryan, Nov 11)
	var lp: Vector3 = h.c + Vector3(h.L * (0.12 if hash(str(s.id)) % 2 == 0 else -0.12), 0.0, 0.0)
	var ld: Vector3 = Vector3(0.0, 0.0, -float(h.stb_z))
	var last = s.get_meta("last_hit", [])
	if last is Array and last.size() >= 3 and fx.now - float(last[2]) < 2.0:
		lp = last[0]
		ld = last[1]
	s.set_meta("lance_line", [lp, ld])


static func _cut_layout(fx, s, cause: String) -> Dictionary:
	if s.faction == "chorus":
		cause = "rupture"
	elif s.death_big:
		cause = "cut"  # two prepared halves, and the vents/crack use this same bisector
	var r = RandomNumberGenerator.new()
	r.seed = hash(s.id) + 3
	var seeds = seeds_for(s, cause, r)
	# Issue 484: a big hull is blown apart, not sliced. Its pieces follow a fracture plan (uneven pieces, kinked and
	# torn breaks, a bite of hull gone where the core goes off, chips along the break); the seeds stay one per main
	# piece for the older readers.
	var plan := {}
	if (s.death_big and s.faction != "chorus") or s.hull.authored:
		plan = fracture_plan(fx, s, r)
		seeds = plan["seeds"]
	return {"cause": cause, "seeds": seeds, "plan": plan,
		"warp": _waves(r, s.hull.L, s.hull.L * 0.05, 3) if s.faction == "chorus" else []}


static func _freeze_label_frames(s, inv: Transform3D) -> void:
	var src: Node3D = s.hull.destruct_node
	if not is_instance_valid(src) or not src.is_inside_tree(): return
	var frames := {src: inv * src.global_transform}
	for mi in s.hull.destruct_faces.values():
		if is_instance_valid(mi) and mi.is_inside_tree():
			frames[mi] = inv * mi.global_transform
	s.set_meta("death_label_frames", frames)


# Issue 4103: Meridian open-bay hulls (wreck_skin_ratio > 0) with purely transverse seams (no longitudinal span
# peel, e.g. H7_23 and H8_23) route through _cut so they receive 3-octave jagged waves, forged open-bay lips,
# thick petals, interior polish and buried end-cap breaches instead of straight label splits.
# Non-open-bay v2 fixtures (wreck_skin_ratio == 0, e.g. destruct_v2_fixture.glb.gz) and longitudinal-peel v2
# hulls (e.g. Sunward V17_37 / V18_51) stay on the label-split route unchanged.
static func _uses_label_split(s) -> bool:
	if is_same(s, null) or is_same(s.hull, null) or s.hull.destruct_v2.is_empty():
		return false
	if s.faction == "meridian" and s.hull.wreck_skin_ratio > 0.0:
		for seam: Dictionary in s.hull.seams:
			if seam.has("span"):
				return true
		return false
	return true


# Issue 4122 (first built for Meridian's H7_23 and H8_23 in 4103): a frigate or destroyer whose hull really has an inside
# to show breaks like its cruisers do, with a jagged tear, a dorsal-flank blast bite and thrown fragments, a floored
# forged lip (SMALL_SKIN_FLOOR_L) and torn rims. The hull decides, not its name: an authored hull with a built skin
# thickness (wreck_skin_ratio) and at least one crosswise seam to part on. Left out on purpose: cruisers and up, flagships
# and squadrons (their own deaths), the Chorus (it ruptures), label-split hulls (LABELS owns their pieces), and hulls with
# lengthwise seams unless the faction's profile builds them (Sunward's deck peels). A lance kill still cuts in two clean
# halves: fracture_plan drops the bite and the jag on the beam's own break (lance_on).
static func _small_open_bay(s) -> bool:
	if is_same(s, null) or is_same(s.hull, null):
		return false
	if s.death_big or not (s.death_tier in ["small", "destroyer"]) or not s.hull.authored or s.hull.wreck_skin_ratio <= 0.0:
		return false
	var profile := BREAKUP.of(s.faction)
	if profile["organic"] or _uses_label_split(s):
		return false
	var crosswise := false
	for seam: Dictionary in s.hull.seams:
		if not seam.has("span"):
			crosswise = true
		elif not profile["peels"]:
			return false
	return crosswise


# Issue 4122: true when an authored seam's plan path stays inside a straight collar (or has no path at all).
static func _straight_seam(seam: Dictionary, L: float) -> bool:
	if not seam.has("path"):
		return true
	var lo := INF
	var hi := -INF
	for q: Vector2 in seam["path"]:
		lo = minf(lo, q.x)
		hi = maxf(hi, q.x)
	return hi - lo < L * BREAKUP.STRAIGHT_SEAM_L


static func _label_layout(fx, s, cause: String) -> Dictionary:
	var h = s.hull
	var v: Dictionary = h.destruct_v2
	var src: Node3D = h.destruct_node
	var frames: Dictionary = s.get_meta("death_label_frames", {})
	if v.is_empty() or not is_instance_valid(src) or not frames.has(src):
		return {}
	var last = s.get_meta("last_hit", [])
	var near: Vector3 = last[0] if last is Array and last.size() > 0 and last[0] is Vector3 else h.core
	if cause == "cut" and s.has_meta("lance_line"):
		near = s.get_meta("lance_line")[0]
	var distances := PackedFloat32Array()
	for seam in h.seams:
		distances.append(absf((near - (seam["at"] as Vector3)).dot(seam["n"])) if seam.has("span") else _joint_gap(seam, near))
	var limit := 1
	var legal := v
	if s.death_big and cause != "cut" and s.faction != "chorus":
		var kind := _pick_breakup_for(str(s.id), str(s.death_tier), last, cause)
		if not fx.death_story or cause in ["ram", "tidal", "big"] or kind == "three":
			limit = 2
		# The matched plain and cook-off bench rows both need an authored
		# three-piece cut. A nearer longitudinal panel is not that cut.
		if s.get_meta("breakup_force", "") in ["three", "cookoff"]:
			var pairs: Array = v["legal"].filter(func(ids: Array) -> bool:
				return ids.size() == 2 and not h.seams[ids[0]].has("span") and not h.seams[ids[1]].has("span") \
					and LABELS.group(v, ids).size() == 3)
			if not pairs.is_empty():
				legal = v.merged({"legal": pairs}, true)
				limit = 2
	# A held joint remains part of its parent piece for this foundation.
	var opened := LABELS.choose(legal, limit, distances)
	var groups := LABELS.group(v, opened)
	var piece := LABELS.piece_ids(groups, v["segments"].size())
	var xf: Transform3D = frames[src]
	var seeds := PackedVector3Array()
	var sizes: Array = []
	for ids in groups:
		var x := LABELS.extent(v, ids)
		seeds.append(Vector3((xf * Vector3((x.x + x.y) * 0.5, 0.0, 0.0)).x, h.c.y, h.c.z))
		sizes.append(absf((xf.basis * Vector3(x.y - x.x, 0.0, 0.0)).x) / maxf(h.L, 0.001))
	var breaks: Array = []
	for id in opened:
		var seam: Dictionary = h.seams[int(id)].duplicate()
		seam["label_joint"] = int(id)
		var pairs: Array[Vector2i] = []
		for sides in v["joints"][int(id)]["pairs"]:
			var a := int(sides[0])
			var b := int(sides[1])
			if piece[a] == piece[b]: continue
			var pair := Vector2i(piece[a], piece[b])
			if int(v["segments"][a]["bits"][int(id)]) != 0:
				pair = Vector2i(pair.y, pair.x)
			if not pairs.has(pair): pairs.append(pair)
		seam["label_pairs"] = pairs
		breaks.append(seam)
	breaks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["at"].x < b["at"].x)
	var first := 0
	if breaks.size() == 2 and (near - (breaks[1]["at"] as Vector3)).length_squared() < (near - (breaks[0]["at"] as Vector3)).length_squared():
		first = 1
	var transverse: bool = breaks.size() == 2 and not breaks[0].has("span") and not breaks[1].has("span")
	var plan := {"L": h.L, "n_main": groups.size(), "n_frag": 0, "scorch": [],
		"breaks": breaks, "sizes": sizes, "bite_break": first, "breakup": groups.size() == 3 and transverse,
		"authored": true, "bite": {}, "chips": {}}
	return {"plan": plan, "seeds": seeds, "piece": piece, "groups": groups, "opened": opened}


static func _label_faces(s, layout: Dictionary) -> Variant:
	var out: Array = []
	var v: Dictionary = s.hull.destruct_v2
	var frames: Dictionary = s.get_meta("death_label_frames", {})
	var piece: PackedInt32Array = layout["piece"]
	for face in v["joint_faces"]:
		var a := int(face["segment"])
		var b := int(face["other"])
		if piece[a] == piece[b]:
			continue
		var mi := s.hull.destruct_faces.get(face["node"]) as MeshInstance3D
		if not is_instance_valid(mi) or not frames.has(mi) or not mi.mesh is ArrayMesh or mi.mesh.get_surface_count() != 1 or mi.visible:
			return null
		var arrays := mi.mesh.surface_get_arrays(0)
		if mi.mesh.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES or (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			return null
		# These strips never enter the live hull's BVH or wound surfaces.
		out.append({"arrays": arrays, "xf": frames[mi],
			"mat": mi.get_active_material(0), "interior": true, "fmt": 0,
			"whole_piece": piece[a], "joint_face": str(face["node"]),
			"joint": int(face["joint"]), "other_piece": piece[b]})
	return out


# Issue 3038 (load clock, Dec 6: prepare_hulls 6.8 s of a 15.1 s first quick battle and 4.1 s of every repeat, most of
# it waiting on these cuts): a cut under the load cover depends only on its inputs (the hull's surfaces, the ship id's
# seeds and plan, the faction), so the session keeps each finished cover cut and a later battle with the same hull and
# id takes it at once instead of cutting again. Materials are the battle's own: the kept pieces hold each surface's
# material as its index among the inputs' materials and take the new battle's in its place. The same pieces, LOD-free as
# every cover cut is, so a wreck looks exactly as a fresh cut would. Kept until the cap (oldest out first) or the quit.
const SESSION_CUT_LIMIT := 24
const SUNWARD_TORN_IRON_SURFACE := "res://fx/atlases/death/sunward_torn_iron_surface.png"
const SUNWARD_TORN_IRON_NORMAL := "res://fx/atlases/death/sunward_torn_iron_normal.png"
static var _sunward_plate_albedo: Texture2D = null
static var _sunward_plate_normal: Texture2D = null
static var _session_cuts: Dictionary = {}   # bucket [faction, L, seeds] -> Array of entries (see _remember_session_cut)
static var _session_cut_count := 0
static var session_cut_hits := 0   # not GPU: a count for the load bench and checks
static var session_cut_off := false   # not GPU: a switch for checks that need a fresh cut every time


static func _sunward_torn_iron_albedo() -> Texture2D:
	if _sunward_plate_albedo == null:
		_sunward_plate_albedo = ResourceLoader.load(SUNWARD_TORN_IRON_SURFACE, "Texture2D") as Texture2D
	return _sunward_plate_albedo


static func _sunward_torn_iron_normal() -> Texture2D:
	if _sunward_plate_normal == null:
		_sunward_plate_normal = ResourceLoader.load(SUNWARD_TORN_IRON_NORMAL, "Texture2D") as Texture2D
	return _sunward_plate_normal


static func clear_static() -> void:
	CUT_CACHE.flush_writes()
	_sunward_plate_albedo = null
	_sunward_plate_normal = null
	_session_cuts.clear()
	_session_cut_count = 0
	_cut_helper_lock.lock()
	_cut_helper_work.clear()
	_cut_helper_lock.unlock()


# The inputs' materials in one fixed order (surfaces, then label faces); a cached cut stores indexes into this list.
static func _cut_mats(inputs: Dictionary) -> Array:
	var mats: Array = []
	for sd: Dictionary in inputs["surfs"]:
		if not mats.has(sd["mat"]): mats.append(sd["mat"])
	var labels: Dictionary = inputs.get("labels", {})
	if labels.get("faces") is Array:
		for f: Dictionary in labels["faces"]:
			if not mats.has(f["mat"]): mats.append(f["mat"])
	return mats


# The inputs with every material reference taken out: what two battles must share for one cut to serve both.
static func _cut_key(inputs: Dictionary) -> Dictionary:
	var key := inputs.duplicate()
	if key.has("faction"):
		key["faction"] = FactionIds.stem(key["faction"])   # R590: the stem keeps user://death_cuts keys across the rename
	var surfs: Array = []
	for sd: Dictionary in inputs["surfs"]:
		surfs.append(_key_surf(sd))
	key["surfs"] = surfs
	if inputs.has("labels"):
		var labels: Dictionary = (inputs["labels"] as Dictionary).duplicate()
		if labels.get("faces") is Array:
			var faces: Array = []
			for f: Dictionary in labels["faces"]:
				faces.append(_key_surf(f))
			labels["faces"] = faces
		key["labels"] = labels
	# Which surfaces share a material (Artoo on PR 3049): the kept pieces name materials by their place in _cut_mats, so
	# two inputs match only when their surfaces share materials the same way, whatever the materials themselves are.
	var mats := _cut_mats(inputs)
	var pattern := PackedInt32Array()
	for sd: Dictionary in inputs["surfs"]:
		pattern.append(mats.find(sd["mat"]))
	if _faces_in(inputs) is Array:
		for f: Dictionary in _faces_in(inputs):
			pattern.append(mats.find(f["mat"]))
	key["mat_pattern"] = pattern
	return key


static func _faces_in(inputs: Dictionary) -> Variant:
	return (inputs.get("labels", {}) as Dictionary).get("faces")


# A surface without its material, its pose snapped to a ten-thousandth: the same hull settled in another battle reads
# its parts' poses through that battle's own board transform, a millionth off, which is the same cut.
const KEY_SNAP := 0.0001


static func _key_surf(sd: Dictionary) -> Dictionary:
	var d := sd.duplicate()
	d.erase("mat")
	if d.get("xf") is Transform3D:
		var t: Transform3D = d["xf"]
		d["xf"] = [t.basis.x.snapped(Vector3.ONE * KEY_SNAP), t.basis.y.snapped(Vector3.ONE * KEY_SNAP),
			t.basis.z.snapped(Vector3.ONE * KEY_SNAP), t.origin.snapped(Vector3.ONE * KEY_SNAP)]
	if d.get("anchor") is Vector3:
		d["anchor"] = (d["anchor"] as Vector3).snapped(Vector3.ONE * KEY_SNAP)
	return d


static func _swap_piece_mats(pieces: Array, mats: Array, to_index: bool) -> Variant:
	var out: Array = []
	for pc: Dictionary in pieces:
		var copy := pc.duplicate()
		var surfs: Array = []
		for sd: Dictionary in pc["surfs"]:
			var d := sd.duplicate()
			if to_index:
				var i := mats.find(d["mat"])
				if i < 0: return null
				d["mat"] = i
			else:
				var i := int(d["mat"])
				if i < 0 or i >= mats.size(): return null   # never remap past the new list: cut afresh instead
				d["mat"] = mats[i]
			surfs.append(d)
		copy["surfs"] = surfs
		out.append(copy)
	return out


# A finished cover cut joins the session's store (once per inputs).
static func _remember_session_cut(cut: CutWork) -> void:
	if session_cut_off or not cut.cover_cut or cut.pieces.is_empty() or cut.build_live_meshes:
		return
	var inputs := cut.inputs
	var bucket_key := [inputs["faction"], inputs["L"], inputs["seeds"]]
	var key := _cut_key(inputs)
	var bucket: Array = _session_cuts.get_or_add(bucket_key, [])
	for e: Dictionary in bucket:
		if e["key"] == key:
			return
	var pieces = _swap_piece_mats(cut.pieces, _cut_mats(inputs), true)
	if pieces == null:
		return   # a piece drew a material its inputs never named: never keep what cannot be mapped back
	if _session_cut_count >= SESSION_CUT_LIMIT:
		_drop_oldest_session_cut()
		bucket = _session_cuts.get_or_add(bucket_key, [])
	bucket.append({"key": key, "pieces": pieces, "lods": cut.lods, "route": cut.split_route,
		"proxy_surfaces_cut": cut.proxy_surfaces_cut,
		"plan": inputs["plan"], "seeds": inputs["seeds"], "cut_usec": cut.cut_usec, "hulls_usec": cut.hulls_usec,
		"at": Time.get_ticks_usec()})
	_session_cut_count += 1


static func _drop_oldest_session_cut() -> void:
	var at_bucket: Variant = null
	var at_i := -1
	var oldest := 0
	for bk in _session_cuts:
		var b: Array = _session_cuts[bk]
		for i in b.size():
			if at_i < 0 or int(b[i]["at"]) < oldest:
				oldest = int(b[i]["at"])
				at_bucket = bk
				at_i = i
	if at_i < 0:
		return
	var b: Array = _session_cuts[at_bucket]
	b.remove_at(at_i)
	if b.is_empty():
		_session_cuts.erase(at_bucket)
	_session_cut_count -= 1


# A finished CutWork for these inputs from an earlier battle this session, with this battle's materials, or null.
static func _session_cut(inputs: Dictionary) -> CutWork:
	if session_cut_off:
		return null
	var bucket: Array = _session_cuts.get([inputs["faction"], inputs["L"], inputs["seeds"]], [])
	if bucket.is_empty():
		return null
	var key := _cut_key(inputs)
	for e: Dictionary in bucket:
		if e["key"] != key:
			continue
		var pieces = _swap_piece_mats(e["pieces"], _cut_mats(inputs), false)
		if pieces == null:
			return null
		var cut := CutWork.new()
		cut.inputs = inputs
		cut.split_route = e["route"]
		cut.proxy_surfaces_cut = int(e.get("proxy_surfaces_cut", 0))
		cut.lods = e["lods"]
		cut.cut_usec = e["cut_usec"]
		cut.hulls_usec = e["hulls_usec"]
		cut.skip_lods()
		cut.publish_base(pieces, [] as Array[ArrayMesh])
		e["at"] = Time.get_ticks_usec()
		session_cut_hits += 1
		return cut
	return null


# Issue 3990 (Moonshot Phase 2, Lane 1): the same cover cuts kept on disk between launches (fx_death_cut_cache.gd), under
# the session store: a fresh launch's first battle reads each hull's cut instead of cutting it again. Only a pristine
# load-cover cut is kept (precompute sets disk_ok: a living, unwounded hull with no death pose, no label split and no
# refresh), with no LODs and no live meshes, all its inputs plain data (with a live wound or a material inside an input
# the key is "", so that cut never touches the disk). The worker makes the key and reads or writes the entry; the main
# thread sees a finished CutWork either way. Nothing here draws from fx.rng (the cut never does), so a hit leaves the
# battle's random stream as a cold cut does.
static func _disk_key(work: CutWork) -> String:
	if session_cut_off or not work.cover_cut or not work.disk_ok or work.build_live_meshes or not work.lods_skipped() \
			or not CUT_CACHE.enabled():
		return ""
	return CUT_CACHE.key_for(disk_inputs(_cut_key(work.inputs)))


# What the disk key hashes besides the cache's version, the engine and the cut code: the session store's key (the inputs
# with poses snapped to KEY_SNAP, so a millionth of board noise is still the same cut), the breakup table's revision
# (issue 4135: a hull cut under an older profile is never served) and whether the dense hulls' proxy cut is on
# (fx_destruct_proxy.gd, VS_DESTRUCT_PROXY): the same hull splits another way with it off, so an entry cut with the proxy
# never serves a launch without it, or the reverse (Arm B on issue 3990). Read on the cut worker, as the cut's own
# PROXY.wants is.
static func disk_inputs(cut_key: Dictionary) -> Dictionary:
	return {"cut": cut_key, "proxy": PROXY.enabled(), "breakup": BREAKUP.REVISION}


# A hit publishes the stored pieces with this battle's materials, as the session store does, and reports true. A miss
# or a bad entry reports false and the cut runs.
static func _disk_cut(work: CutWork, abort: CutAbort, key: String) -> bool:
	var stored := CUT_CACHE.read(key)
	if stored.is_empty():
		return false
	var mats := _cut_mats(work.inputs)
	if int(stored["mat_count"]) != mats.size():
		CUT_CACHE.note("rejects")
		return false
	var pieces = _swap_piece_mats(stored["pieces"], mats, false)
	if pieces == null:
		CUT_CACHE.note("rejects")
		return false
	work.split_route = stored["route"]
	work.proxy_surfaces_cut = int(stored["proxy_surfaces_cut"])
	work.cut_usec = int(stored["cut_usec"])
	work.hulls_usec = int(stored["hulls_usec"])
	work.disk_hit = true
	if abort.publish_base(work, pieces, [] as Array[ArrayMesh]):
		abort.publish_lods(work, [], [] as Array[ArrayMesh], 0)   # as a cold cover cut ends: LODs skipped, "cut ready"
	return true


# The plain-data payload for a finished cold cut, made before its pieces are published, or empty when it cannot be kept.
static func _disk_payload(work: CutWork, pieces: Array) -> Dictionary:
	if pieces.is_empty() or not work.lods_skipped():
		return {}
	var mats := _cut_mats(work.inputs)
	var indexed: Variant = _swap_piece_mats(pieces, mats, true)
	if is_same(indexed, null):
		return {}
	return {"pieces": indexed, "route": work.split_route, "mat_count": mats.size(),
		"proxy_surfaces_cut": work.proxy_surfaces_cut, "cut_usec": work.cut_usec, "hulls_usec": work.hulls_usec}


# Issue 3055: an untouched cover cut can go back to the stage. A ship must own its piece materials
# exclusively once it takes the cut. Nothing from a damaged, removed, or dead ship goes back.
static func park_clean_cut(fx, s) -> void:
	var job: Dictionary = s.get_meta("cut_job", {})
	if s.dead or s.gone or s.has_meta("death_start") or s.damage_revision != 0 or s.damage_pending() or not job.get("built", false) \
			or not job.has("stage_stock_key") or (job.get("meshes", []) as Array).is_empty():
		return
	var key: Array = job["stage_stock_key"]
	var stock: Dictionary = fx.stage_cut_stock
	stock.erase(key)
	if stock.size() >= fx.STAGE_CUT_STOCK_LIMIT:
		stock.erase(stock.keys()[0])
	stock[key] = job
	s.remove_meta("cut_job")


static func _stage_cut_key(s, under_cover: bool) -> Array:
	if not under_cover or s.dead or s.damage_revision != 0:
		return []
	var code: String = s.hull.code
	var asset: String = s.stage_asset_key
	return [asset, s.id, s.faction] if not asset.is_empty() else []


# Gather the hull's settled surfaces on the main thread, then give the worker a read-only snapshot.
static func precompute(fx, s, cause := "blast", under_cover := false, shared_cuts: Variant = null, refresh := false, opening := false) -> void:
	if fx.get("closed") == true:   # issue 1435: a released fx takes no new cuts
		return
	if fx.get("passive") == true:   # issue 1434: the title backdrop never dies
		return
	if s.weight <= 0 or s.gone or s.has_meta("cut_task") or s.has_meta("cut_job"):
		return
	if not is_instance_valid(s.root) or not s.root.is_inside_tree():
		return   # F3: the ship's node was freed before its staggered cut came round
	var has_labels: bool = _uses_label_split(s)
	if has_labels and not s.dead:
		return   # label splits read only the final wound snapshot, not a speculative live cut
	if s.damage_pending():
		if not s.dead:
			s.set_meta("cut_after_damage", cause)
		return
	s.remove_meta("cut_after_damage")
	var layout: Dictionary = s.get_meta("death_cut_layout", {})
	if layout.is_empty():
		layout = _cut_layout(fx, s, cause)
	var label_layout := _label_layout(fx, s, cause) if has_labels else {}
	var seeds: PackedVector3Array = layout["seeds"]
	var inv: Transform3D = s.root.global_transform.affine_inverse()
	var hull_inv := Transform3D.IDENTITY
	var surfs: Array = []
	if s.hull.authored:
		# Seams and damage entries live in the analysis pose; ShipView may since have bobbed or banked the mesh.
		var motion: Transform3D = s.get_meta("death_hull_motion", s.hull_motion())
		hull_inv = motion.affine_inverse()
		inv = hull_inv * inv
	var death_poses := {}
	for pose: Dictionary in s.get_meta("death_poses", []):
		if is_instance_valid(pose["mi"]):
			death_poses[pose["mi"]] = pose["pose"]
	var covered: bool = under_cover and fx.stage_hull_stock and s.hull.authored and not s.dead and death_poses.is_empty()
	for mesh_i in s.meshes.size():
		var m = s.meshes[mesh_i]
		if not is_instance_valid(m): continue   # a ship part freed under a live ship (1204 bot runs)
		var mi = m as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_inside_tree():
			continue
		# Rupture sheds the flexible organ whole. The fixed recessed wall stays
		# with the hull, and a precut never copies a skin in its bind pose.
		if s.hull.drops_from_wreck(mi, s.root):
			continue
		# A deferred cut must not bake in the jolt or roll that the death animation already applies.
		var xf: Transform3D = hull_inv * death_poses[mi] if death_poses.has(mi) else inv * mi.global_transform
		if covered:
			xf = s.cover_frame(mi, xf)
		for si in mi.mesh.get_surface_count():
			var mat: Material = mi.get_active_material(si)
			var src_mat: Material = mi.mesh.surface_get_material(si)
			var sd := {"arrays": s.current_arrays(mi, si, true), "xf": xf, "mat": mat, "interior": s.hull.authored and HULL.interior_material(src_mat), "fmt": (mi.mesh as ArrayMesh).surface_get_format(si) if mi.mesh is ArrayMesh else 0}
			if sd["interior"]:
				var role := str(src_mat.get_meta("interior_role", src_mat.resource_name)).to_lower()
				sd["kit_detail"] = role in ["deck", "core", "machinery", "frame", "glass_strut"] or "core" in role
				if s.faction != "chorus" and src_mat is BaseMaterial3D:
					var base := src_mat as BaseMaterial3D
					sd["room_finish"] = base.albedo_texture == null and base.normal_texture == null and HULL.interior_orm(base) == null
					if base.emission_enabled and base.emission_texture != null and role in ["wall", "core"]:
						sd["fixture_lens"] = true
			if _keep_wreck_paint(s.faction) and not sd["interior"]:
				sd["source_slot"] = Vector2i(mesh_i, si)
			# issue 600: the hull plating surface (<code>_hull, RECIPE.md stage 7) tears with the insides under it; only the
			# parts surfaces carry machines
			if s.hull.authored and src_mat != null and String(src_mat.resource_name).ends_with("_hull"): sd["skin"] = true
			# issue 600 (R226): a turret's turning mesh is a machine on its own node: it rides whole with the piece under its
			# pivot (the ring's machine box holds the pivot)
			var tk: int = s.hull._turret_above(mi, s.root)
			if tk >= 0:
				sd["tur"] = tk
				var turret: Node3D = s.hull.turrets[tk]["node"]
				var anchor := inv * turret.global_transform if turret.is_inside_tree() else xf
				sd["anchor"] = s.cover_frame(turret, anchor).origin if covered else anchor.origin
				if not label_layout.is_empty():
					sd["owner"] = s.hull.destruct_v2["owners"].get("turrets", {}).get(String(turret.name), -1)
			elif not label_layout.is_empty():
				var parent: Node = mi
				var door: Dictionary = s.hull.destruct_v2["owners"]["doors"]
				while parent != null and parent != s.root:
					if door.has(String(parent.name)):
						sd["owner"] = door[String(parent.name)]
						break
					parent = parent.get_parent()
			surfs.append(sd)
	var meridian_open_bay: bool = s.faction == "meridian" and s.hull.wreck_skin_ratio > 0.0 and s.hull.authored
	var small_bay: bool = _small_open_bay(s)
	var inputs := {"seeds": seeds, "surfs": surfs, "cause": layout["cause"], "organic": s.faction == "chorus", "faction": s.faction, "L": s.hull.L,
		"cap_kind": CAP_GLASS if s.faction == "glasswrights" else (CAP_FLESH if s.faction == "chorus" else CAP_METAL),
		"plan": layout["plan"], "authored": s.hull.authored,
		"ragged": s.death_big or meridian_open_bay or small_bay, "warp": layout["warp"],
		"sites": s.death_big and s.faction != "chorus", "sp": s.hull.sp, "sn": s.hull.sn}
	inputs["seam_tell"] = (s.faction == "sunward" or MERIDIAN.active(s)) and s.death_big   # issue 3139: Meridian too
	var skin_ratio: float = s.hull.wreck_skin_ratio
	if small_bay:
		skin_ratio = maxf(skin_ratio, BREAKUP.SMALL_SKIN_FLOOR_L)
		inputs["small_open_bay"] = true
	if skin_ratio <= 0.0 and s.faction == "sunward" and s.hull.authored:
		# Issue 2966 r3: existing baked Sunward hulls with authored interior rooms (such as Bastion V17_37)
		# still open cleanly even before a rebuild stamps wreck_skin_ratio into their contract.
		for sd_w: Dictionary in surfs:
			if bool(sd_w.get("interior", false)) and not bool(sd_w.get("room_finish", false)):
				skin_ratio = 0.011
				break
	if skin_ratio > 0.0:
		inputs["wreck_skin"] = skin_ratio * s.hull.L
		inputs["cut_texel_maps"] = _cut_texel_maps(surfs)
	var live_wounds: Array = (s._dmg_job.get("ents", []) as Array).filter(func(e: BREACH.Ent) -> bool: return e.has_cut())
	if (s.faction == "sunward" or (s.faction == "meridian" and skin_ratio > 0.0)) and not live_wounds.is_empty():
		inputs["open_wounds"] = live_wounds
	if not label_layout.is_empty():
		label_layout["faces"] = _label_faces(s, label_layout)
		label_layout["scorch_r"] = minf(s.hull.W, s.hull.L * 0.12) * 0.5
		label_layout["rooms"] = s.hull.destruct_v2["rooms"]
		label_layout["wounds"] = live_wounds
		if label_layout["faces"] is Array:
			inputs["labels"] = label_layout
	# sp/sn are the registered ship's finished sample arrays. The cut never joins hull analysis.
	var stock_key := _stage_cut_key(s, under_cover) if fx.stage_hull_stock else []
	if not stock_key.is_empty() and fx.stage_cut_stock.has(stock_key):
		var old: Dictionary = fx.stage_cut_stock[stock_key]
		# Same asset alone is not enough: keep the cut's pose, seeds, room layout and exact paint bindings.
		var input_key := _cut_key(inputs)
		if old["stage_stock_input"] == input_key and old["stage_stock_mats"] == _cut_mats(inputs):
			fx.stage_cut_stock.erase(stock_key)
			old["stage_stock_hit"] = true
			# Issue 3990 (Astra R1): these pieces come from the kept stage's stock, not from this load's disk read, so the
			# last battle's disk_cut never travels with them (finish_precompute's diagnostics and the load clock)
			old["disk_cut"] = false
			old["cut_ready_at"] = fx.now
			s.set_meta("cut_job", old)
			fx.count_install("stage cut reused")
			return
		fx.count_install("stage cut changed inputs" if old["stage_stock_input"] != input_key else "stage cut changed paint")
	var cut: CutWork
	var matches: Array = []
	if shared_cuts != null and not opening:
		# Ship IDs still seed the break. Same class and seeds narrow the search, and every input must still match.
		var key := [s.faction, s.get_meta("cut_class", ""), seeds]
		matches = shared_cuts.get_or_add(key, [])
		for candidate: CutWork in matches:
			if inputs == candidate.inputs:
				cut = candidate
				break
	if cut == null and under_cover and shared_cuts != null:
		cut = _session_cut(inputs)   # issue 3038: the same hull and id cut earlier this session
		if cut != null:
			matches.append(cut)
	if cut == null:
		cut = CutWork.new()
		cut.inputs = inputs
		cut.cover_cut = under_cover and shared_cuts != null   # issue 3038: only the load cover's cuts join the session store
		# Issue 3990 (Arm B): the disk keeps only a pristine cover cut: a living hull with no damage rebuilt or waiting as a
		# live wound, no death pose, no label split and no speculative refresh. The key would miss on most of these anyway;
		# this says so before any hashing.
		cut.disk_ok = cut.cover_cut and not s.dead and not refresh and s.damage_revision == 0 and live_wounds.is_empty() \
			and death_poses.is_empty() and not has_labels
		# Load cover can share cut arrays across ships. Live cuts own their meshes so each wreck can paint its own surfaces.
		# Issue 3212: headless bot runs overlap retired cuts with the next battle's main-thread mesh builds on Godot's
		# non-thread-safe dummy MeshStorage RID_Owner (same dummy limit fx_breach.gd documents); keep mesh upload on main there.
		cut.build_live_meshes = not under_cover and shared_cuts == null and not (fx.async_shield_skins and DisplayServer.get_name() == "headless")
		if not s.dead:
			cut.skip_lods()
		# A speculative live refresh need not compete with rendering and physics on their high-priority lanes.
		cut.use_helpers = not refresh and not opening
		_init_dirs()
		RUPTURE.interior_of(s.faction)
		# Label cuts start at death and can overlap. Leave helpers free for the next dying hull.
		var share_lanes: bool = (under_cover or inputs.has("labels")) and fx.ships.size() > 1
		if not opening:
			cut.task = fx.submit_death_cut(_run_cut.bind(cut, fx.cut_abort, share_lanes))
		if shared_cuts != null and not opening:
			matches.append(cut)
	var job := inputs.duplicate()
	if not stock_key.is_empty():
		job["stage_stock_key"] = stock_key
		job["stage_stock_input"] = _cut_key(inputs)
		job["stage_stock_mats"] = _cut_mats(inputs)
	if inputs.has("labels"):
		job["plan"] = label_layout["plan"]
		job["seeds"] = label_layout["seeds"]
	job["damage_revision"] = s.damage_revision
	job["session_cut"] = cut.task < 0 and cut.base_ready()   # the exact cover cut from an earlier battle, with this ship's paint rebound
	job["out"] = null
	if s.dead:
		job["death_priority"] = true
	# Freeze pose and paint now. An earlier lethal hit can still take the live path.
	if opening:
		fx.queue_opening_cut(s, job, cut)
		return
	s.set_meta("cut_job", job)
	s.set_meta("cut_work", cut)
	s.set_meta("cut_task", cut.task)
	if s.dead:
		_poll_dying_cut(fx, s, job)
	elif not under_cover:
		fx.later(fx.now + 0.5, func l_prebuild() -> void: _prebuild(fx, s))


# Private meshes even for a session or disk hit. The session store keeps
# arrays only. Dummy MeshStorage must stay on main (issue 3212).
static func run_opening_cut(cut: CutWork, abort: CutAbort, upload: bool) -> void:
	if not cut.base_ready():
		_run_cut(cut, abort, true)
	if not upload or abort.cancelled():
		return
	var meshes: Array[ArrayMesh] = []
	for piece: Dictionary in cut.pieces:
		var mesh := _piece_geometry(piece, [], abort)
		if is_same(mesh, null):
			return
		meshes.append(mesh)
	cut.opening_meshes = meshes


static func _usable_cut_fallback(job: Dictionary) -> bool:
	if job.is_empty() or not bool(job.get("built", false)):
		return false
	var out: Variant = job.get("out")
	var meshes: Variant = job.get("meshes")
	return out is Array and not (out as Array).is_empty() \
		and meshes is Array and (meshes as Array).size() == (out as Array).size()


static func _prepare_death_cut(fx, s, cause: String) -> void:
	var job: Dictionary = s.get_meta("cut_job") if s.has_meta("cut_job") else {}
	if s.cut_matches_damage(job):
		if _keep_wreck_paint(s.faction):
			# The fallback can also have been built before death. Neither cut may repaint on the swap.
			var prev: Dictionary = s.get_meta("cut_prev") if s.has_meta("cut_prev") else {}
			if s.cut_matches_damage(prev) and prev.get("built", false) and not prev.get("paint_ready", false):
				prev["death_priority"] = true
				prev.get_or_add("paint_next", 0)
				fx.prioritize_death_pieces(s, prev)
			if job.get("built", false) and not job.get("paint_ready", false):
				job["death_priority"] = true
				job.get_or_add("paint_next", 0)
				fx.prioritize_death_pieces(s, job)
		if not job.get("built", false):
			# Issue 4217: an in-flight post-damage refresh already matches damage_revision, so keep any
			# already-built prior cut as cut_stale_fallback in case the in-flight recut hits the wall cap.
			if not _small_open_bay(s) and not s.has_meta("cut_stale_fallback") and s.has_meta("cut_prev"):
				var prev_fb: Variant = s.get_meta("cut_prev")
				if prev_fb is Dictionary and _usable_cut_fallback(prev_fb as Dictionary):
					s.set_meta("cut_stale_fallback", prev_fb as Dictionary)
			if not job.get("death_priority", false):
				# An arrival or refresh may already be cutting or uploading when the ship dies.
				job["death_priority"] = true
				if s.has_meta("cut_work"):
					var cut: CutWork = s.get_meta("cut_work")
					cut.skip_lods()
					_poll_dying_cut(fx, s, job)
				else:
					fx.prioritize_death_pieces(s, job)
		return
	# Issue 4217: retain an already-built prior cut as a last-resort fallback ONLY if the fresh
	# post-damage recut truly times out at the wall clock, so breached capitals break into real
	# wreck pieces instead of vanishing into split_route = "none".
	var stale: Dictionary = {}
	if not _small_open_bay(s):
		for key in ["cut_job", "cut_prev", "cut_stale_fallback"]:
			if s.has_meta(key):
				var cand: Variant = s.get_meta(key)
				if cand is Dictionary and _usable_cut_fallback(cand as Dictionary):
					stale = cand as Dictionary
					break
	if s.has_meta("cut_job") or s.has_meta("cut_task") or s.has_meta("cut_prev") or s.has_meta("cut_stale_fallback"):
		fx.discard_ship_cut(s)
	if not stale.is_empty():
		s.set_meta("cut_stale_fallback", stale)
	if not s.damage_pending():
		precompute(fx, s, cause)


# A lethal volley can leave several wounds behind the live rebuild. Start the death cut when the last one settles.
static func damage_settled(fx, s) -> void:
	if not s.get_meta("death_hulk", true) and not s.has_meta("death_hidden"):
		_prepare_death_cut(fx, s, str(s.get_meta("death_cause", "blast")))


class CutWork extends RefCounted:
	var task := -1
	var inputs: Dictionary
	var build_live_meshes := false
	var cover_cut := false   # issue 3038: made by the load cover's hull prep (precompute under_cover with shared_cuts)
	var disk_hit := false   # issue 3990: the pieces came from fx_death_cut_cache.gd (an earlier launch's identical cut)
	var disk_ok := false   # issue 3990: a pristine cover cut (precompute), the only kind the disk reads or keeps
	var use_helpers := true
	var split_route := "cut"
	var proxy_surfaces_cut := 0   # issue 3080: dense surfaces cut with PROXY.plan_pieces
	# The progress lock publishes the immutable base once the cut, seals and shapes are ready.
	# Optional LOD results are only read after joining the task.
	var pieces: Array
	var base_meshes: Array[ArrayMesh]
	var opening_meshes: Array[ArrayMesh]   # read after join only
	var lod_meshes: Array[ArrayMesh]
	var lods: Array
	var cut_usec := 0
	# Read after joining. Surface stages sum worker time across overlapping surfaces.
	var surface_usec := {"refine": 0, "classify": 0, "pack": 0}
	var envelope_usec := 0
	var seal_usec := 0
	var hulls_usec := 0
	var mesh_usec := 0
	var _progress_lock := Mutex.new()
	var _stage := "cut queued"
	var _base_ready := false
	var _skip_lods := false

	func skip_lods() -> void:
		_progress_lock.lock()
		_skip_lods = true
		_progress_lock.unlock()

	func lods_skipped() -> bool:
		_progress_lock.lock()
		var skipped := _skip_lods
		_progress_lock.unlock()
		return skipped

	func note_proxy_surface() -> void:
		_progress_lock.lock()
		proxy_surfaces_cut += 1
		_progress_lock.unlock()

	func note_surface_times(refine: int, classify: int, pack: int) -> void:
		_progress_lock.lock()
		surface_usec["refine"] = int(surface_usec["refine"]) + refine
		surface_usec["classify"] = int(surface_usec["classify"]) + classify
		surface_usec["pack"] = int(surface_usec["pack"]) + pack
		_progress_lock.unlock()

	func set_stage(value: String) -> void:
		_progress_lock.lock()
		_stage = value
		_progress_lock.unlock()

	func stage() -> String:
		_progress_lock.lock()
		var value := _stage
		_progress_lock.unlock()
		return value

	func publish_base(value: Array, meshes: Array[ArrayMesh]) -> void:
		_progress_lock.lock()
		pieces = value
		base_meshes = meshes
		_base_ready = true
		_stage = "LOD"
		_progress_lock.unlock()

	func publish_lods(levels: Array, meshes: Array[ArrayMesh], elapsed: int) -> void:
		_progress_lock.lock()
		if not _skip_lods:
			lods = levels
			lod_meshes = meshes
		mesh_usec = elapsed
		_stage = "cut ready"
		_progress_lock.unlock()

	func base_ready() -> bool:
		_progress_lock.lock()
		var ready := _base_ready
		_progress_lock.unlock()
		return ready


class CutAbort extends RefCounted:
	var _lock := Mutex.new()
	var _cancelled := false

	func cancel() -> void:
		_lock.lock()
		_cancelled = true
		_lock.unlock()

	func cancelled() -> bool:
		_lock.lock()
		var stopped := _cancelled
		_lock.unlock()
		return stopped

	# A cancellation during the final mesh upload must win before the base becomes visible.
	func publish_base(work: CutWork, pieces: Array, meshes: Array[ArrayMesh]) -> bool:
		_lock.lock()
		var publish := not _cancelled
		if publish:
			work.publish_base(pieces, meshes)
		_lock.unlock()
		return publish

	# The last LOD upload can outlive cancellation. Keep the published base untouched.
	func publish_lods(work: CutWork, levels: Array, meshes: Array[ArrayMesh], elapsed: int) -> void:
		_lock.lock()
		if not _cancelled:
			work.publish_lods(levels, meshes, elapsed)
		_lock.unlock()


static func _run_cut(work: CutWork, abort: CutAbort, share_lanes: bool) -> void:
	var job := work.inputs
	var tc := Time.get_ticks_usec()
	# Issue 3990: a pristine load-cover cut may be on disk from an earlier launch. The key hashes the hull's geometry, so
	# it is made here on the worker, never on the main thread.
	var disk_key := _disk_key(work)
	if not disk_key.is_empty() and _disk_cut(work, abort, disk_key):
		return
	if not disk_key.is_empty():
		CUT_CACHE.note("cold")
	work.set_stage("cut")
	if job.has("wreck_skin"):
		var maps: Vector2 = job["cut_texel_maps"]
		var job_surfs: Array = job["surfs"]
		var density := _hull_texel_density(job_surfs, maps.x, abort)
		job = job.merged({"cut_uv_scale": maxf(_section_texel_scale(float(job["L"])), 1.02 * density / maxf(maps.y, 1.0))})
	var pieces: Array = []
	if job.has("labels"):
		pieces = _split_labels(job, abort, work.use_helpers, share_lanes)
		if not pieces.is_empty():
			work.split_route = "labels"
			var labels: Dictionary = job["labels"]
			job = job.merged({"plan": labels["plan"], "seeds": labels["seeds"]}, true)
			if bool(job.get("seam_tell", false)):
				for pc: Dictionary in pieces:
					if abort.cancelled(): return
					_seal_edges(pc, abort)
				_trace_tell(pieces)
				for pc: Dictionary in pieces: pc.erase("_seal")
	if pieces.is_empty():
		pieces = _cut(job, abort, share_lanes, work)
	if abort.cancelled():
		return
	work.cut_usec = Time.get_ticks_usec() - tc
	var th := Time.get_ticks_usec()
	work.set_stage("piece hulls and sites")
	_piece_hulls(pieces, abort)
	if abort.cancelled():
		return
	work.hulls_usec = Time.get_ticks_usec() - th   # issue 1395: includes each piece's reach (_piece_reach)
	if bool(job["sites"]):
		var job_plan: Dictionary = job["plan"]
		var n_main: int = int(job_plan["n_main"]) if not job_plan.is_empty() else pieces.size()
		var sp: PackedVector3Array = job["sp"]
		var sn: PackedVector3Array = job["sn"]
		var seeds: PackedVector3Array = job["seeds"]
		var site_plan: Dictionary = job_plan if work.split_route == "cut" else {}
		var off_break := SUNWARD_SITE_OFF_BREAK if str(job.get("faction", "")) == "sunward" else 0.0
		for i in mini(n_main, pieces.size()):
			if abort.cancelled():
				return
			var pc: Dictionary = pieces[i]
			var cen: Vector3 = pc["cen"]
			pc["sec_sites"] = _piece_sites_in(sp, sn, seeds, cen, 5, site_plan, i, off_break)
	var tm := Time.get_ticks_usec()
	var base_meshes: Array[ArrayMesh] = []
	if work.build_live_meshes:
		work.set_stage("piece meshes")
		for pc: Dictionary in pieces:
			var mesh := _piece_geometry(pc, [], abort)
			if is_same(mesh, null):
				return
			base_meshes.append(mesh)
	# Capture plain data under sole ownership. Only Pass 4 publishes before packing and writing.
	var disk_payload := _disk_payload(work, pieces) if not disk_key.is_empty() else {}
	var background := not disk_payload.is_empty() and CUT_CACHE.pass4_enabled()
	var disk_bytes := PackedByteArray()
	if not disk_payload.is_empty() and not background:
		disk_bytes = CUT_CACHE.pack(disk_key, disk_payload)
	# Issue 2336: a death can use the base even if a native LOD call is already in flight.
	# From here the worker only reads the published base. It never changes a mesh main might have claimed.
	if not abort.publish_base(work, pieces, base_meshes):
		return
	if background:
		CUT_CACHE.write_async(disk_key, disk_payload)
	elif not disk_bytes.is_empty():
		CUT_CACHE.write(disk_key, disk_bytes)
	var lods: Array = []
	for pc: Dictionary in pieces:
		if work.lods_skipped():
			break
		var levels: Array[Dictionary] = []
		var keep_rim: bool = pc.has("cap") or work.split_route == "labels"
		var pc_surfs: Array = pc["surfs"]
		for sd: Dictionary in pc_surfs:
			if abort.cancelled():
				return
			if work.lods_skipped():
				break
			var sd_arr: Array = sd["arrays"]
			levels.append(_wreck_lods(sd_arr, keep_rim, abort))
		lods.append(levels)
	if abort.cancelled():
		return
	var meshes: Array[ArrayMesh] = []
	if work.build_live_meshes and not work.lods_skipped():
		# Only replace the meshes that have LODs, and never hold up the published base.
		meshes = base_meshes.duplicate()
		for i in lods.size():
			if work.lods_skipped():
				break
			var levels: Array = lods[i]
			if levels.any(func(level: Dictionary) -> bool: return not level.is_empty()):
				var pc_lod: Dictionary = pieces[i]
				var mesh := _piece_geometry(pc_lod, levels, abort)
				if is_same(mesh, null):
					return
				meshes[i] = mesh
	abort.publish_lods(work, lods, meshes, Time.get_ticks_usec() - tm)


# When the cut is done, upload the pieces' meshes while the battle is quiet, so the break-up itself only shows them
# (the first break-up cost a 35 ms frame when it built them on the spot).
static func _prebuild(fx, s) -> void:
	if s.dead:
		return   # the priority poll takes over from the half-second speculative timer
	if not finish_precompute(fx, s):
		fx.later(fx.now + 0.5, func l_prebuild() -> void: _prebuild(fx, s))
	else:
		s._cut_refresh(fx)


static func _poll_dying_cut(fx, s, job: Dictionary) -> void:
	if s.gone or not is_same(s.get_meta("cut_job", {}), job) or finish_precompute(fx, s):
		return
	fx.later(fx.now + 0.000001, _poll_dying_cut.bind(fx, s, job))


static func finish_precompute(fx, s) -> bool:
	if not s.has_meta("cut_task") or s.has_meta("death_hidden"):
		return true
	var tid: int = s.get_meta("cut_task")
	var job: Dictionary = s.get_meta("cut_job", {})
	var cut: CutWork = s.get_meta("cut_work") if s.has_meta("cut_work") else null
	var worker_done: bool = fx.finish_death_cut(tid)
	if not worker_done:
		if not job.get("death_priority", false) or cut == null or not cut.base_ready():
			return false
		# Reap the optional tail separately. No join is needed to queue the base upload.
		cut.skip_lods()
		fx.collect_death_cut(tid)
	s.remove_meta("cut_task")
	if cut != null:
		s.remove_meta("cut_work")
		# Each wreck's materials, shapes and motion are set independently. The cut arrays stay shared.
		var pieces: Array = []
		for piece: Dictionary in cut.pieces:
			pieces.append(piece.duplicate())
		job["out"] = pieces
		job["partitioned"] = not pieces.is_empty()
		job["cut_ready_at"] = fx.now
		job["split_route"] = cut.split_route
		job["disk_cut"] = cut.disk_hit   # issue 3990: the pieces came from an earlier launch's entry (diagnostics, the load clock)
		job["proxy_surfaces_cut"] = cut.proxy_surfaces_cut
		job["proxy_cut_used"] = cut.split_route == "cut" and cut.proxy_surfaces_cut > 0
		if job.has("labels") and cut.split_route == "cut":
			job["plan"] = cut.inputs["plan"]
			job["seeds"] = cut.inputs["seeds"]
		job["cut_usec"] = cut.cut_usec
		job["hulls_usec"] = cut.hulls_usec
		if worker_done and not cut.opening_meshes.is_empty():
			job["prepared_meshes"] = cut.opening_meshes
		if worker_done and cut.task >= 0 and not job.get("session_cut", false):
			_remember_session_cut(cut)   # issue 3038: a later battle with this hull and id reuses it
		if cut.build_live_meshes:
			job["prepared_meshes"] = cut.lod_meshes if worker_done and not cut.lod_meshes.is_empty() else cut.base_meshes
		if worker_done:
			job["mesh_usec"] = cut.mesh_usec
			job["lods"] = cut.lods  # immutable index arrays can also be shared by ships with identical cuts
	if not job.has("meshes"):
		job["meshes"] = []
		fx.queue_death_pieces(s, job)
	return true


# Issue 2336: live geometry is already built. The main-thread slice paints it and gives it its collision shape.
# Shared cuts under load cover still build private meshes a surface at a time.
static func build_pieces(fx, s, job: Dictionary, deadline: int, skip_paint := false) -> bool:
	if s.has_meta("death_hidden") or fx.ships.get(s.id) != s:
		return true
	var t0 := Time.get_ticks_usec()
	var meshes: Array = job["meshes"]
	var prepared: Array = job.get("prepared_meshes", [])
	var lods: Array = job.get("lods", [])
	var pieces: Array = job.get("out", []) if job.get("out") != null else []
	var budgeted := deadline >= 0
	while meshes.size() < pieces.size():
		var i := meshes.size()
		var pc: Dictionary = pieces[i]
		var mesh: ArrayMesh = prepared[i] if not prepared.is_empty() else job.get("upload_mesh")
		if prepared.is_empty():
			if mesh == null:
				mesh = ArrayMesh.new()
			var first := int(job.get("upload_surface", 0))
			var levels: Array = lods[i] if i < lods.size() else []
			for si in range(first, _piece_surface_count(pc)):
				var upload_start := Time.get_ticks_usec()
				_upload_piece_surface(mesh, pc, si, levels)
				fx.pend("piece_mesh_upload", upload_start)
				if budgeted and Time.get_ticks_usec() >= deadline:
					# The next slice resumes this piece without uploading any surface twice.
					job["upload_mesh"] = mesh
					job["upload_surface"] = si + 1
					job["build_max_usec"] = maxi(int(job.get("build_max_usec", 0)), Time.get_ticks_usec() - t0)
					fx.pend("piece_meshes", t0)
					return false
			job.erase("upload_mesh")
			job.erase("upload_surface")
		# A single dense piece can carry dozens of materials. Resume on the
		# same private mesh, without re-uploading it or exposing a partial piece.
		pc["dstyle"] = dstyle(s)
		var material_start := Time.get_ticks_usec()
		var next := _paint_piece(mesh, pc, false, fx, int(job.get("material_surface", 0)), deadline)
		fx.pend("piece_materials", material_start)
		if next >= 0:
			job["material_surface"] = next
			job["upload_mesh"] = mesh
			job["upload_surface"] = _piece_surface_count(pc)
			break
		job.erase("material_surface")
		job.erase("upload_mesh")
		job.erase("upload_surface")
		meshes.append(mesh)
		if pc.has("hull"):
			var shape_start := Time.get_ticks_usec()
			pc["shape"] = safe_convex(pc["hull"])
			fx.pend("piece_shape", shape_start)
		if budgeted and Time.get_ticks_usec() >= deadline: break
	job["build_max_usec"] = maxi(int(job.get("build_max_usec", 0)), Time.get_ticks_usec() - t0)
	fx.pend("piece_meshes", t0)
	job["built"] = meshes.size() == pieces.size()
	if job["built"] and not skip_paint and s.dead and _keep_wreck_paint(s.faction) and fx.now < _wreck_paint_deadline(s):
		return _prepare_wreck_paint(fx, s, job, pieces, meshes, deadline)
	return job["built"]


# Hull attributes keep their vertex format; private damage materials add burnt backs.
# The opaque slag surface is built here with the piece, before death when possible.
static func _piece_mesh(pc: Dictionary, weathered := false, fx = null) -> ArrayMesh:
	return _piece_materials(_piece_geometry(pc), pc, weathered, fx)


static func _piece_surface_count(pc: Dictionary) -> int:
	return (pc["surfs"] as Array).size() + int(pc.has("cap"))


static func _upload_piece_surface(am: ArrayMesh, pc: Dictionary, si: int, lods: Array) -> void:
	var surfs: Array = pc["surfs"]
	if si < surfs.size():
		var sd: Dictionary = surfs[si]
		var arrays: Array = sd["arrays"]
		var flags := int(sd.get("fmt", 0)) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
		var levels: Dictionary = lods[si] if si < lods.size() else {}
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], levels, flags)
	else:
		var cap_arr: Array = pc["cap"]
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cap_arr)


static func _piece_geometry(pc: Dictionary, lods: Array = [], abort: CutAbort = null) -> ArrayMesh:
	var am := ArrayMesh.new()
	for si in _piece_surface_count(pc):
		if not is_same(abort, null) and abort.cancelled():
			return null
		_upload_piece_surface(am, pc, si, lods)
	return am


# Use native screen-error LODs for dense wreck surfaces. Keep their full base
# arrays (used by contact and close shots), their torn caps and their shadows.
# Only the cut worker does the optional simplification, never the split frame.
static func _wreck_lods(arrays: Array, keep_rim := false, abort: CutAbort = null) -> Dictionary:
	var indices: Variant = arrays[Mesh.ARRAY_INDEX]
	if not indices is PackedInt32Array:
		return {}
	var idx_arr: PackedInt32Array = indices
	if idx_arr.size() < 768:
		return {}
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	importer.generate_lods(60.0, 25.0, [])
	if not is_same(abort, null) and abort.cancelled():
		return {}
	# generate_lods can split hard edges. Only borrow its indices when they
	# still refer to this piece's original vertex order.
	var lod_verts: PackedVector3Array = importer.get_surface_arrays(0)[Mesh.ARRAY_VERTEX]
	var src_verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if lod_verts != src_verts:
		return {}
	var levels := {}
	var rim := _open_edges(idx_arr) if keep_rim else {}
	for i in importer.get_surface_lod_count(0):
		if not is_same(abort, null) and abort.cancelled():
			return {}
		var level := importer.get_surface_lod_indices(0, i)
		# The cap stays at full detail. An LOD must keep the same open edges
		# against it, or simplification can leave a crack at the torn rim.
		if not keep_rim or _open_edges(level) == rim:
			levels[importer.get_surface_lod_size(0, i)] = level
	return levels


static func _open_edges(indices: PackedInt32Array) -> Dictionary:
	var seen := {}
	for i in range(0, indices.size(), 3):
		for j in 3:
			var a := indices[i + j]
			var b := indices[i + (j + 1) % 3]
			var edge := Vector2i(mini(a, b), maxi(a, b))
			seen[edge] = int(seen.get(edge, 0)) + 1
	var rim := {}
	for edge: Vector2i in seen:
		if int(seen[edge]) == 1:
			rim[edge] = true
	return rim


# Neon's work audit (PR 1902, Fable M2): a piece mesh built ahead of the death carries a wreck interior stamped with the
# time it was built, so its wreck look was fully settled on the first frame. At the break its interior surfaces take the
# wreck interior of the death moment (fx.wreck_interior keys by it), so the look settles in over WRECK_SETTLE from then.
static func _restamp_interiors(fx, am: ArrayMesh, pc: Dictionary, wet := {}, finishes := {}) -> void:
	# Leave the authored rooms unsooted with the story off, except for the Chorus's own rupture finish.
	if fx == null or (not fx.death_story and wet.is_empty()): return
	if wet.is_empty() and pc.has("room_clocks"):
		# These materials are private to this mesh. Start the same clock as
		# wreck_interior without rebuilding and rebinding every room at split.
		var t0 := snappedf(fx.now, 0.1)
		for room: ShaderMaterial in pc["room_clocks"].values():
			room.set_shader_parameter("fx_wreck_t0", t0)
		return
	var si := 0
	for sd in pc["surfs"]:
		if bool(sd.get("interior", false)) and not sd.has("joint_face") and si < am.get_surface_count():
			var mat: Material = _wreck_room(fx, sd, pc)
			if not wet.is_empty() and BREACH.v2_on() and mat is ShaderMaterial:
				# One copy per source for this death. The WreckHull carries its own split plane.
				if not finishes.has(mat):
					var finish := mat.duplicate() as ShaderMaterial
					RUPTURE.bind_tissue(finish, wet, "v2_")
					finishes[mat] = finish
				mat = finishes[mat]
			am.surface_set_material(si, mat)
		si += 1


static func _wreck_room(fx, sd: Dictionary, pc: Dictionary) -> Material:
	var finish: Array = pc.get("room_finish", []) if sd.get("room_finish", false) else []
	var mat: Material = fx.wreck_interior(sd["mat"], String(pc.get("faction", "")), float(pc.get("L", 1.0)), finish)
	# Issue 2966 r3: Sunward authored room surfaces that already carry real riveted interior trim maps
	# (such as V17_37_inside_1..7 on interior_kit 2 bakes) use stock_trim on the wreck so crisp panel relief
	# renders instead of falling back to flat muddy section_colour. Reuses the already-compiled INTERIOR_WRECK shader.
	if String(pc.get("faction", "")) == "sunward" and not bool(sd.get("room_finish", false)) and mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		var stock_v: Variant = sm.get_shader_parameter("stock_trim")
		var norm_v: Variant = sm.get_shader_parameter("has_normal")
		var orm_v: Variant = sm.get_shader_parameter("has_orm")
		var has_stock := stock_v is bool and bool(stock_v)
		var has_norm := norm_v is bool and bool(norm_v)
		var has_orm := orm_v is bool and bool(orm_v)
		if not has_stock and sm.get_shader_parameter("base_tex") != null and has_norm and has_orm:
			var cache: Dictionary = pc.get_or_add("_sunward_trim_mats", {})
			var key := sm.get_instance_id()
			if not cache.has(key):
				var copy := sm.duplicate() as ShaderMaterial
				copy.set_shader_parameter("stock_trim", true)
				var base_col: Variant = copy.get_shader_parameter("base_albedo")
				if base_col is Color:
					var bc := base_col as Color
					if bc.r > 1.0 or bc.g > 1.0 or bc.b > 1.0:
						copy.set_shader_parameter("base_albedo", Color(minf(bc.r, 1.0), minf(bc.g, 1.0), minf(bc.b, 1.0), bc.a))
				var floor_v: Variant = copy.get_shader_parameter("fixture_floor")
				var floor_f := float(floor_v) if (floor_v is float or floor_v is int) else 0.0
				if copy.get_shader_parameter("base_em_tex") != null and floor_f <= 0.0:
					var role_v: Variant = copy.get_shader_parameter("role")
					var srole_v: Variant = copy.get_shader_parameter("section_role")
					var role_i := int(role_v) if (role_v is int or role_v is float) else 0
					var srole_i := int(srole_v) if (srole_v is int or srole_v is float) else 0
					if role_i == 2:
						copy.set_shader_parameter("fixture_floor", HULL.FIXTURE_FLOOR)
					elif srole_i == 4:
						copy.set_shader_parameter("fixture_floor", 0.35)
						copy.set_shader_parameter("lamp_hdr", 1.0)
				cache[key] = copy
			return cache[key]
	return mat


static func _rupture_depth_plane(pc: Dictionary, cen: Vector3, seeds: PackedVector3Array,
		i: int, mid: Vector3, length: float) -> Vector4:
	var at: Vector3 = pc.get("split_at", mid)
	var axis: Vector3 = pc.get("split_axis", Vector3.RIGHT)
	if not pc.has("split_at") and i < seeds.size() and seeds.size() > 1:
		var neighbour := 0 if i != 0 else 1
		for j in seeds.size():
			if j != i and seeds[i].distance_squared_to(seeds[j]) < seeds[i].distance_squared_to(seeds[neighbour]):
				neighbour = j
		at = (seeds[i] + seeds[neighbour]) * 0.5
		axis = (seeds[i] - seeds[neighbour]).normalized()
	if axis.dot(cen - at) < 0.0:
		axis = -axis
	axis /= maxf(length * 0.18, 0.001)
	return Vector4(axis.x, axis.y, axis.z, -axis.dot(at))


# The piece's materials, in surface order (main thread).
static func _piece_materials(am: ArrayMesh, pc: Dictionary, weathered := false, fx = null) -> ArrayMesh:
	_paint_piece(am, pc, weathered, fx, 0, -1)
	return am


# Return the first unpainted surface, or -1 when the piece can take a shape.
static func _paint_piece(am: ArrayMesh, pc: Dictionary, weathered: bool, fx, first: int, deadline: int) -> int:
	if first == 0:
		pc.erase("room_clocks")
	if first == 0 and (pc["surfs"] as Array).any(func(sd: Dictionary) -> bool: return sd.get("room_finish", false)):
		pc["room_finish"] = _section_finish_maps(pc)
	var surfs: Array = pc["surfs"]
	for si in range(first, surfs.size()):
		if si > first and deadline >= 0 and Time.get_ticks_usec() >= deadline:
			return si
		var sd: Dictionary = surfs[si]
		if sd.has("joint_face"):
			if not pc.has("joint_mats"): pc["joint_mats"] = []
			if pc["joint_mats"].is_empty(): pc["joint_mats"].append(_slag_material(pc))
			am.surface_set_material(si, pc["joint_mats"][0])
			continue
		if bool(sd.get("interior", false)):
			# issue 1077 (prototype): the grouped wreck keeps its torn insides in view up close, and the live inside paint read
			# as flat grey slabs there (pass 3, c26), so a strained wreck's insides are powered down and sooted
			# R416 5.3 (Wounds V2): the faction's own interior shader carries on into the wreck (fx.wreck_interior)
			var room: Material = _wreck_room(fx, sd, pc) if fx != null and fx.death_story else sd["mat"]
			if fx != null and fx.death_story and room is ShaderMaterial and _keep_wreck_paint(pc.get("faction", "")) and BREACH.v2_on():
				var clocks: Dictionary = pc.get_or_add("room_clocks", {})
				if not clocks.has(room):
					clocks[room] = room.duplicate()
				room = clocks[room]
			am.surface_set_material(si, room)
			continue
		var length := float(pc.get("section_scale", 1.0))
		var organic := bool(pc.get("organic", false))
		var base: ShaderMaterial = fx.hull_damage_template(sd["mat"], 1.0, organic) if fx != null else null
		var hull_mat: ShaderMaterial = base.duplicate() if base != null else HULL.damage_material(sd["mat"], Transform3D.IDENTITY, {}, length, organic, weathered)
		if base != null:
			hull_mat.set_shader_parameter("fx_burnt_cell", Vector3.ONE * maxf(length * 0.05, 0.001))
		hull_mat.set_shader_parameter("fx_power", 0.0)
		hull_mat.set_shader_parameter("fx_weather", 0.8 if weathered else 0.0)
		var rim = (pc.get("dstyle", {}) as Dictionary).get("rim")
		if rim is Color: hull_mat.set_shader_parameter("fx_scorch_col", rim)
		# Issue 1741 (JOINT_B, Nov 23: every wreck's scorched plating glittered with dots in the faction rim colour at 6 s):
		# with Wounds V2 on, a wreck piece's plating carries its faction's wound profile, so the scorch keeps the
		# faction's soot weight and only steel (Sunward, Hullbreakers) keeps a few cooling embers (fx_hull.gd EXTERIOR)
		if WOUNDS.v2():
			var wv := BREACH.wound_of(String(pc.get("faction", "sunward")))
			HULL.set_v2(hull_mat, wv if wv is Dictionary else {})
		# issue 484: blackened, heat-stained plating round the wound (fx_hull.gd DAMAGE_UNIFORMS, fx_scorch)
		var scorch: Array = pc.get("scorch", [])
		if not scorch.is_empty():
			hull_mat.set_shader_parameter("fx_scorch_count", mini(scorch.size(), 8))
			hull_mat.set_shader_parameter("fx_scorch", scorch.slice(0, 8))
			hull_mat.set_shader_parameter("fx_scorch_heat", 0.0)
			var hm: Array = pc.get("hull_mats", [])
			hm.append(hull_mat)
			pc["hull_mats"] = hm
		if si < am.get_surface_count():
			am.surface_set_material(si, hull_mat)
	if pc.has("cap"):
		if first < surfs.size() and deadline >= 0 and Time.get_ticks_usec() >= deadline:
			return surfs.size()
		var mat := _slag_material(pc)
		am.surface_set_material(mini(surfs.size(), am.get_surface_count() - 1), mat)
		pc["cap_mat"] = mat
	return -1


static func _keep_wreck_paint(faction: String) -> bool:
	return faction in ["sunward", "glasswrights", "meridian"]   # issue 4183: Layer 1 plate tone and detail relief on H7_23's halves


# Issue 2966 r8b (Artoo on eea5342f): the painted copy's back-face depth line is Sunward only until a matched Glasswright
# wreck capture shows it; Glasswright keeps the live shader as it is.
static func _wreck_depth_copy(faction: String) -> bool:
	return faction == "sunward"


const WRECK_PAINT_GRACE := 0.25


static func _wreck_paint_deadline(s) -> float:
	return float(s.get_meta("death_split", INF)) + WRECK_PAINT_GRACE


# Use the same budgeted queue as the mesh build, including for cuts built before death.
# Copy the powered-down plating, never an interior or a cut face, and reuse the live shader.
static func _prepare_wreck_paint(fx, s, job: Dictionary, pieces: Array, meshes: Array, deadline: int) -> bool:
	if job.get("paint_ready", false): return true
	if s.has_meta("death_power_queue"): return false
	var t0 := Time.get_ticks_usec()
	var clock: Array = job.get_or_add("paint_clock", [])
	var shaders: Dictionary = job.get_or_add("paint_shaders", {})
	var i := int(job.get("paint_next", 0))
	var si := int(job.get("paint_surface", 0))
	while i < pieces.size() and (deadline < 0 or Time.get_ticks_usec() < deadline):
		var pc: Dictionary = pieces[i]
		var mesh: ArrayMesh = meshes[i]
		if si == (pc["surfs"] as Array).size():
			i += 1
			si = 0
		else:
			_prepare_wreck_surface(s, pc, mesh, si, clock, shaders)
			si += 1
	job["paint_next"] = i
	job["paint_surface"] = si
	job["paint_ready"] = i == pieces.size()
	if job["paint_ready"]: job.erase("paint_shaders")
	fx.pend("piece_wreck_paint", t0)
	return job["paint_ready"]


static func _prepare_wreck_surface(s, pc: Dictionary, mesh: ArrayMesh, si: int, clock: Array, shaders: Dictionary) -> void:
	var sd: Dictionary = pc["surfs"][si]
	if not sd.has("source_slot"): return
	var slot: Vector2i = sd["source_slot"]
	if slot.x >= s.meshes.size(): return
	var live := s.meshes[slot.x] as MeshInstance3D
	if not is_instance_valid(live) or live.mesh == null or slot.y >= live.mesh.get_surface_count(): return
	var source := live.get_active_material(slot.y)
	if source == null: return
	var mat := source.duplicate() as Material
	if mat is ShaderMaterial:
		# Issue 2966 r8: the painted Sunward copy keeps the live shader but its back faces sit a hair behind, like the
		# fixed wreck's (fx_hull.gd wreck_copy_shader), so back-to-back plates no longer draw black bands.
		if _wreck_depth_copy(s.faction):
			mat.shader = HULL.wreck_copy_shader(mat.shader)
		if not shaders.has(mat.shader):
			shaders[mat.shader] = mat.shader.code
		var code: String = shaders[mat.shader]
		if code.contains("uniform float death_age"):
			clock.append([source, mat])
		if code.contains("uniform mat4 fx_hull_frame;"):
			mat.set_shader_parameter("fx_hull_frame", Transform3D.IDENTITY)
		if code.contains("uniform vec3 fx_strain_k"):
			mat.set_shader_parameter("fx_strain_k", Vector3.ZERO)
		if s.faction == "glasswrights" and code.contains("uniform vec2 glass_web_span"):
			mat.set_shader_parameter("glass_web_span", Vector2.ZERO)
		var pose: Transform3D = sd["source_pose"]
		if code.contains("uniform bool wreck_part_space") and pose != Transform3D.IDENTITY:
			mat.set_shader_parameter("wreck_part_space", true)
			mat.set_shader_parameter("wreck_to_part", pose.affine_inverse())
			mat.set_shader_parameter("wreck_normal_to_part", pose.basis.transposed())
		# Issue 2966 r6: the copied live plating can still carry fx_v2 -1 (never damaged before death), which ran the
		# legacy voxel ember grid over the engine pods and guns. A wreck piece always takes its faction's wound profile.
		if WOUNDS.v2() and code.contains("uniform int fx_v2"):
			var wv = BREACH.wound_of(String(pc.get("faction", s.faction)))
			HULL.set_v2(mat, wv if wv is Dictionary else {})
		var scorch: Array = pc.get("scorch", [])
		if not scorch.is_empty() and code.contains("uniform vec4 fx_scorch[8]"):
			var old: Variant = mat.get_shader_parameter("fx_scorch")
			var marks := scorch.slice(0, 6)
			if old is Array or old is PackedVector4Array:
				marks.append_array(Array(old).slice(0, int(mat.get_shader_parameter("fx_scorch_count"))))
			mat.set_shader_parameter("fx_scorch_count", mini(marks.size(), 8))
			mat.set_shader_parameter("fx_scorch", marks.slice(0, 8))
			var hull_mats: Array = pc.get("hull_mats", [])
			var index := hull_mats.find(mesh.surface_get_material(si))
			if index >= 0: hull_mats[index] = mat
	_wreck_power_off(mat)
	mesh.surface_set_material(si, mat)


static func _wreck_power_off(mat: Material) -> void:
	if mat is ShaderMaterial and mat.shader != null and mat.shader.code.contains("uniform float fx_power"):
		mat.set_shader_parameter("fx_power", 0.0)
		if mat.shader.code.contains("uniform float death_hold"):
			# Disconnected hull parts cannot keep following the live lights-out clock.
			mat.set_shader_parameter("death_hold", 1.0)
			mat.set_shader_parameter("glass_web_span", Vector2.ZERO)
	elif mat is BaseMaterial3D:
		mat.emission_enabled = false


# Only the changing lights-out clock is copied on the swap. All paint and scorch are already installed.
static func _finish_wreck_paint(job: Dictionary) -> void:
	for pair: Array in job.get("paint_clock", []):
		var source: ShaderMaterial = pair[0]
		var mat: ShaderMaterial = pair[1]
		mat.set_shader_parameter("death_age", source.get_shader_parameter("death_age"))
		_wreck_power_off(mat)
	job.erase("paint_clock")


static func _slag_material(pc: Dictionary) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	var LYS = FX_LAYERS.mod("scorch")   # issue 2419 scorch layer (off: unchanged)
	mat.shader = HULL.shared_shader(SLAG if LYS == null else LYS.slag(SLAG), "death piece slag")
	var kind := int(pc.get("cap_kind", CAP_METAL))
	mat.set_shader_parameter("cap_kind", kind)
	var faction := String(pc.get("faction", "glasswrights" if kind == CAP_GLASS else ("chorus" if kind == CAP_FLESH else "sunward")))
	var profile := RUPTURE.interior_of(faction)
	RUPTURE.bind_interior(mat, profile)
	if pc.get("faction", "") == "hullbreakers":
		mat.set_shader_parameter("cold_soot", true)
	if kind == CAP_GLASS:
		mat.set_shader_parameter("cap_albedo", _cap_albedo("glasswrights", "glass", Vector3(0.32, 0.32, 0.32)))
	elif kind == CAP_FLESH:
		mat.set_shader_parameter("cap_albedo", RUPTURE.role_rgb(profile, "organ"))
		mat.set_shader_parameter("cap_bone", RUPTURE.role_rgb(profile, "bone"))
		_bind_chorus_trim(mat, pc)
	if kind == CAP_METAL and str(pc.get("faction", "")) == "sunward":
		mat.set_shader_parameter("plate_on", true)
		mat.set_shader_parameter("plate_albedo", _sunward_torn_iron_albedo())
		mat.set_shader_parameter("plate_normal", _sunward_torn_iron_normal())
	if kind != CAP_FLESH:
		_bind_section_trim(mat, pc)
		mat.set_shader_parameter("section_shadow_gap", clampf(float(pc.get("L", 1.0)) * 0.0005, 0.002, 0.02))
	mat.set_shader_parameter("section_scale", pc.get("section_scale", 1.0))
	_style_heat(mat, pc.get("dstyle", {}), "heat_")
	# Issue 4135 (Ryan's pick 4A): the edge's last colour as it cools. Metal ends in dull red; cold glass light and
	# Eclipse violet keep their own (ember null).
	var edge := BREAKUP.of(faction)
	mat.set_shader_parameter("cool_pow", BREAKUP.COOL_POW)
	if kind == CAP_METAL and edge["ember"] is Color:
		mat.set_shader_parameter("heat_cool", edge["ember"])
	return mat


# Stage 7 shares a tileable flesh trim across the Chorus rooms. Use its three
# matching maps, not the non-tileable atlas of the outside of the hull.
static func _bind_chorus_trim(mat: ShaderMaterial, pc: Dictionary) -> void:
	for sd: Dictionary in pc.get("surfs", []):
		if not sd.get("interior", false) or sd.has("joint_face"): continue
		var src: Material = sd.get("mat")
		if src != null and src.has_meta("fx_hull_source"): src = src.get_meta("fx_hull_source")
		if not src is BaseMaterial3D: continue
		var b := src as BaseMaterial3D
		if str(b.get_meta("interior_role", "organ")) not in ["organ", "gland"]: continue
		var orm := HULL.interior_orm(b)
		if b.albedo_texture == null or not b.normal_enabled or b.normal_texture == null or orm == null: continue
		mat.set_shader_parameter("section_albedo", b.albedo_texture)
		mat.set_shader_parameter("section_albedo_tint", b.albedo_color)
		mat.set_shader_parameter("section_normal", b.normal_texture)
		mat.set_shader_parameter("section_orm", orm)
		mat.set_shader_parameter("section_has_albedo", true)
		mat.set_shader_parameter("section_has_normal", true)
		mat.set_shader_parameter("section_has_orm", true)
		return


# Prefer the small Interior Kit trim that stage 7 shares across the roles.
# On older exports keep the ship's normal and roughness variation, never project its exterior paint onto the opening.
static func _bind_section_trim(mat: ShaderMaterial, pc: Dictionary) -> void:
	var maps := _section_finish_maps(pc)
	if maps[0] != null:
		mat.set_shader_parameter("section_normal", maps[0])
		mat.set_shader_parameter("section_has_normal", true)
	if maps[1] != null:
		mat.set_shader_parameter("section_orm", maps[1])
		mat.set_shader_parameter("section_has_orm", true)


static func _section_finish_maps(pc: Dictionary) -> Array[Texture2D]:
	var normal: Texture2D
	var orm: Texture2D
	var skin: BaseMaterial3D
	for sd: Dictionary in pc.get("surfs", []):
		if sd.has("joint_face"): continue
		var src: Material = sd.get("mat")
		if src != null and src.has_meta("fx_hull_source"): src = src.get_meta("fx_hull_source")
		if not src is BaseMaterial3D: continue
		var b := src as BaseMaterial3D
		if sd.get("skin", false) and skin == null: skin = b
		if not sd.get("interior", false): continue
		var packed := HULL.interior_orm(b)
		if normal == null and b.normal_enabled: normal = b.normal_texture
		if packed == null: continue
		if orm == null: orm = packed
		if b.normal_enabled and b.normal_texture != null:
			normal = b.normal_texture
			orm = packed
			break
	if skin != null:
		if normal == null and skin.normal_enabled: normal = skin.normal_texture
		if orm == null: orm = HULL.interior_orm(skin)
	return [normal, orm]


static func _cap_albedo(faction: String, role: String, fallback: Vector3) -> Vector3:
	var rgb = RUPTURE.interior_of(faction).get("roles", {}).get(role)
	return Vector3(float(rgb[0]), float(rgb[1]), float(rgb[2])) if rgb is Array and rgb.size() >= 3 else fallback


# Issue 600 (R186, RULEBOOK 5.17): an authored hull's insides were whole slabs (an A16 deck is a few triangles up to half
# the ship long), and each triangle went whole to the piece its centre lay in, so decks and bulkheads stuck out of the
# broken hull as big flat squares. Every triangle that crosses a tear (the seam paths with their waves, the bite, the
# chips) is now split along it until its edges are shorter than REFINE_EPS of the length (about a pixel at camera 170),
# then each small triangle goes to its own piece: the insides and the plating tear at the same ragged line.
# An edge is split by a rule of its two end points alone (they lie on different pieces, or a point between them does),
# so two triangles that share an edge split it the same way and the outer skin stays sealed for _seal_piece. A machine's
# box never splits (every point in it is the machine's piece). A large inside triangle whose middle lies on another piece
# is also split (insides are not sealed, so it may leave a T-junction).
const REFINE_EPS := 0.012
const REFINE_EPS_SKIN := 0.02
const REFINE_CAP := 200000   # new points per surface at most (a guard; A16 needs a few thousand)
const DEFER_PIECE := -2     # ordered skin refinement left only the centroid lookup for the block pass


# pre (issue 3080): each triangle's piece where the stand-in already knows it (-1: ask _inside_piece), or empty.
static func _refine(plan: Dictionary, vl_in: PackedVector3Array, arr: Array, idx: PackedInt32Array, eps: float, interior: bool, abort: CutAbort = null, whole_faces := false,
		pre: PackedInt32Array = PackedInt32Array(), defer_skin := false) -> Dictionary:
	var vl := vl_in.duplicate()   # the source arrays are shared with the live ship: never grown in place
	var n0 := vl.size()
	var nrm := PackedVector3Array()
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n0: nrm = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	var tng := PackedFloat32Array()
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == n0 * 4: tng = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
	var uv := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n0: uv = (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
	var uv2 := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n0: uv2 = (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
	var col := PackedColorArray()
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n0: col = (arr[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
	var vp := PackedInt32Array()
	vp.resize(n0)
	vp.fill(-9)
	var mids := {}
	var eps2 := eps * eps
	var sample := float(plan["L"]) * 0.03
	var out_idx := PackedInt32Array()
	var out_piece := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var refined := 0
	var calm := _calm_plan(plan) if interior and whole_faces else {}
	var proxy_hits: Array[int] = [0]
	var part_piece := _small_parts(plan, vl, idx, abort, calm, pre, proxy_hits) if interior and whole_faces else PackedInt32Array()
	if interior and whole_faces and part_piece.is_empty() and idx.size() >= 3: return {}
	var proxy_assigned: int = proxy_hits[0]
	for t in range(0, idx.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return {}
		var a0 := idx[t]
		var b0 := idx[t + 1]
		var c0 := idx[t + 2]
		if not part_piece.is_empty():
			var pp := part_piece[t / 3]
			if pp == SMALL_PART_DROP: continue
			if pp >= 0:
				out_idx.append(a0)
				out_idx.append(b0)
				out_idx.append(c0)
				out_piece.append(pp)
				continue
		# On the exterior, no edge sample can cross a break in a decided patch.
		# Interior faces still need the ordered tear and shared-midpoint rules.
		var known: int = pre[t / 3] if not pre.is_empty() else -1
		if known >= 0 and not interior:
			proxy_assigned += 1
			out_idx.append(a0)
			out_idx.append(b0)
			out_idx.append(c0)
			out_piece.append(known)
			continue
		var p0 := vl[a0]
		var p1 := vl[b0]
		var p2 := vl[c0]
		if maxf(p0.distance_squared_to(p1), maxf(p1.distance_squared_to(p2), p2.distance_squared_to(p0))) < eps2:
			# issue 3080: a triangle whose whole patch is in one piece (pre >= 0) takes that piece and is never torn across
			# two; every other triangle keeps the old _inside_piece test and lookup.
			if known >= 0:
				proxy_assigned += 1
			var pk0 := known
			if known < 0:
				pk0 = DEFER_PIECE if defer_skin else _inside_piece(plan, calm, vl, vp, a0, b0, c0, interior)
			if pk0 < 0 and pk0 != DEFER_PIECE: continue
			out_idx.append(a0)
			out_idx.append(b0)
			out_idx.append(c0)
			out_piece.append(pk0)
			continue
		# bisection can cycle on slivers at the tear (a split that leaves a child as long as its parent), so each triangle
		# splits at most twice per halving of its longest edge down to eps; a triangle stopped there stays whole (a
		# T-junction at most, and only on a piece boundary, where the two sides are sealed apart anyway)
		var dmax := mini(30, 3 * int(ceil(log(sqrt(maxf(p0.distance_squared_to(p1), maxf(p1.distance_squared_to(p2), p2.distance_squared_to(p0)))) / eps) / log(2.0))) + 4)
		stack.append(a0)
		stack.append(b0)
		stack.append(c0)
		stack.append(0)
		while not stack.is_empty():
			refined += 1
			if (refined & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return {}
			var n := stack.size()
			var a := stack[n - 4]
			var b := stack[n - 3]
			var c := stack[n - 2]
			var depth := stack[n - 1]
			stack.resize(n - 4)
			if depth >= dmax:
				var pk := DEFER_PIECE if defer_skin else _inside_piece(plan, calm, vl, vp, a, b, c, interior)
				if pk < 0 and pk != DEFER_PIECE: continue
				out_idx.append(a)
				out_idx.append(b)
				out_idx.append(c)
				out_piece.append(pk)
				continue
			var marks := 0
			var longest := 0.0
			for ei in 3:
				var ia: int = a if ei == 0 else (b if ei == 1 else c)
				var ib: int = b if ei == 0 else (c if ei == 1 else a)
				var qa := vl[ia]
				var qb := vl[ib]
				var l2 := qa.distance_squared_to(qb)
				longest = maxf(longest, l2)
				var key: int = mini(ia, ib) * 16777216 + maxi(ia, ib)
				var got: int = int(mids.get(key, -2))
				if got == -2:
					got = -1
					if l2 >= eps2 and vl.size() - n0 < REFINE_CAP:
						if vp[ia] == -9: vp[ia] = _piece_at(plan, qa)
						if vp[ib] == -9: vp[ib] = _piece_at(plan, qb)
						var cut := vp[ia] != vp[ib]
						if not cut and l2 > sample * sample:
							# a long edge can pass a tooth, a chip or the bite with both ends on one piece: look between
							var k := clampi(int(ceil(sqrt(l2) / sample)), 2, 12)
							for j in range(1, k):
								if _piece_at(plan, qa.lerp(qb, float(j) / k)) != vp[ia]:
									cut = true
									break
						if cut:
							got = vl.size()
							vl.append((qa + qb) * 0.5)
							vp.append(-9)
							if not nrm.is_empty():
								var nn := nrm[ia] + nrm[ib]
								nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
							if not tng.is_empty():
								var tv := Vector3(tng[ia * 4] + tng[ib * 4], tng[ia * 4 + 1] + tng[ib * 4 + 1], tng[ia * 4 + 2] + tng[ib * 4 + 2])
								tv = tv.normalized() if tv.length_squared() > 1e-12 else Vector3(tng[ia * 4], tng[ia * 4 + 1], tng[ia * 4 + 2])
								tng.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tng[ia * 4 + 3]]))
							if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
							if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
							if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
					mids[key] = got
				m[ei] = got
				if got >= 0: marks += 1
			if marks == 0 and interior and longest >= eps2 and vl.size() - n0 < REFINE_CAP:
				# a big inside panel whose middle lies on another piece (the bite, a chip): split it anyway
				if vp[a] == -9: vp[a] = _piece_at(plan, vl[a])
				if _piece_at(plan, (vl[a] + vl[b] + vl[c]) / 3.0) != vp[a]:
					for ei in 3:
						var ia: int = a if ei == 0 else (b if ei == 1 else c)
						var ib: int = b if ei == 0 else (c if ei == 1 else a)
						var key: int = mini(ia, ib) * 16777216 + maxi(ia, ib)
						var got := vl.size()
						vl.append((vl[ia] + vl[ib]) * 0.5)
						vp.append(-9)
						if not nrm.is_empty():
							var nn := nrm[ia] + nrm[ib]
							nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
						if not tng.is_empty(): tng.append_array(tng.slice(ia * 4, ia * 4 + 4))
						if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
						if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
						if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
						mids[key] = got
						m[ei] = got
					marks = 3
			if marks == 0:
				var pk := DEFER_PIECE if defer_skin else _inside_piece(plan, calm, vl, vp, a, b, c, interior)
				if pk < 0 and pk != DEFER_PIECE: continue
				out_idx.append(a)
				out_idx.append(b)
				out_idx.append(c)
				out_piece.append(pk)
				continue
			var mab := m[0]
			var mbc := m[1]
			var mca := m[2]
			var kids: Array
			if marks == 3:
				kids = [a, mab, mca, mab, b, mbc, mca, mbc, c, mab, mbc, mca]
			elif marks == 1:
				if mab >= 0: kids = [a, mab, c, mab, b, c]
				elif mbc >= 0: kids = [a, b, mbc, a, mbc, c]
				else: kids = [a, b, mca, mca, b, c]
			elif mca < 0: kids = [mab, b, mbc, a, mab, mbc, a, mbc, c]
			elif mab < 0: kids = [mbc, c, mca, b, mbc, mca, b, mca, a]
			else: kids = [mca, a, mab, c, mca, mab, c, mab, b]
			for i in kids.size():
				stack.append(int(kids[i]))
				if i % 3 == 2: stack.append(depth + 1)
	var out := arr.duplicate()
	if not nrm.is_empty(): out[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): out[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): out[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): out[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): out[Mesh.ARRAY_COLOR] = col
	return {"vl": vl, "arr": out, "idx": out_idx, "piece": out_piece, "proxy_assigned": proxy_assigned}


# Issue 2966 r9 (Neon look r8: the bow's "black triangles" and the starboard chunk wall). Traced to the triangle on the
# PC pilot's own frame (contrib/opus/tools/issue2966/pixel_pick.py on a headless replay of the same bench row): no two
# faces fight there. The black right triangles are frame webs (the Vigil's longitudinal girder plates, about 0.27 game
# units) cut by the tear into split-step triangles, half of each little quad kept on the thrown bow fragment and half
# dropped or sent to the next piece, then lit edge-on by the key so they read as holes in the deck behind them. The
# room kit is built from small closed parts (frames median 0.27, deck plates 0.61; L is 14.5), smaller than a few
# split steps, so the per-triangle tear could only shred them. A small part now breaks as a part: whole with its piece
# when all of it lies on one piece, gone (blown out) when the tear runs through it, never left as shards. Big walls and
# decks still tear along the wave as before. -1 for a triangle of a big part (the old path), SMALL_PART_DROP to drop.
const SMALL_PART := 0.05            # of the length: a welded inside part no longer than this breaks whole
const SMALL_PART_DROP := -2
const SMALL_PART_WELD := 0.0005     # of the length: corners closer than this are one corner (flat-shaded parts)


static func _small_parts(plan: Dictionary, vl: PackedVector3Array, idx: PackedInt32Array, abort: CutAbort, calm := {},
		pre: PackedInt32Array = PackedInt32Array(), proxy_hits: Array[int] = []) -> PackedInt32Array:
	var L := float(plan["L"])
	var q := maxf(L * SMALL_PART_WELD, 1e-6)
	var weld := {}
	var wid := PackedInt32Array()
	wid.resize(vl.size())
	var wpos := PackedVector3Array()
	for i in vl.size():
		if (i & 4095) == 0 and not is_same(abort, null) and abort.cancelled(): return PackedInt32Array()
		var k := Vector3i(roundi(vl[i].x / q), roundi(vl[i].y / q), roundi(vl[i].z / q))
		var w: int = int(weld.get(k, -1))
		if w < 0:
			w = wpos.size()
			weld[k] = w
			wpos.append(vl[i])
		wid[i] = w
	# union-find over welded corners: one root per closed part
	var root := PackedInt32Array(range(wpos.size()))
	for t in range(0, idx.size() - 2, 3):
		var ra := _uf_find(root, wid[idx[t]])
		for k: int in [1, 2]:
			var rb := _uf_find(root, wid[idx[t + k]])
			if ra != rb:
				root[rb] = ra
	var lo := {}
	var hi := {}
	for w in wpos.size():
		var r := _uf_find(root, w)
		if lo.has(r):
			lo[r] = (lo[r] as Vector3).min(wpos[w])
			hi[r] = (hi[r] as Vector3).max(wpos[w])
		else:
			lo[r] = wpos[w]
			hi[r] = wpos[w]
	# a small part's piece: the same for every corner and its middle, else it is torn through and dropped
	var decided := {}
	for w in wpos.size():
		if (w & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return PackedInt32Array()
		var r := _uf_find(root, w)
		var ext: Vector3 = (hi[r] as Vector3) - (lo[r] as Vector3)
		if maxf(ext.x, maxf(ext.y, ext.z)) > L * SMALL_PART:
			continue
		var pk := _piece_at(plan, wpos[w])
		var got: int = int(decided.get(r, -9))
		if got == -9:
			pk = pk if _piece_at(plan, ((lo[r] as Vector3) + (hi[r] as Vector3)) * 0.5) == pk else SMALL_PART_DROP
			decided[r] = pk
		elif got != pk:
			decided[r] = SMALL_PART_DROP
	var out := PackedInt32Array()
	out.resize(idx.size() / 3)
	for t in range(0, idx.size() - 2, 3):
		out[t / 3] = int(decided.get(_uf_find(root, wid[idx[t]]), -1))
	_whole_quads(plan, calm, vl, idx, wid, wpos, out, abort, pre, proxy_hits)
	return out


# Issue 2966 r10 (Neon look r9: 8 to 10 dark right triangles still across the bow plate). After r9 the small parts break
# whole, but a long frame web or wall (over SMALL_PART) was still bisected along the wavy tear, and the bisection leaves
# half-square steps, each turned edge-on to the key on a tumbling fragment: a dark right triangle. The kit's faces are
# small flat quads (frames: 99 percent under 0.055 L), so a long part now tears at its own quad joints: a quad whose four
# corners lie on one piece goes whole to it, and a quad the tear runs through is blown out with the strip. A quad lying
# along the break (a bulkhead the tear runs through edgewise) keeps the r8 path: sending it whole to the piece of its
# middle left 2 inside triangles outside their piece (death_seam_check). Faces bigger than WHOLE_QUAD still tear by
# bisection as before.
const WHOLE_QUAD := 0.06            # of the length: a big part's flat quad (or lone triangle) at most this long tears whole


static func _whole_quads(plan: Dictionary, calm: Dictionary, vl: PackedVector3Array, idx: PackedInt32Array, wid: PackedInt32Array,
		wpos: PackedVector3Array, out: PackedInt32Array, abort: CutAbort,
		pre: PackedInt32Array = PackedInt32Array(), proxy_hits: Array[int] = []) -> void:
	var L := float(plan["L"])
	var lim2 := L * WHOLE_QUAD * L * WHOLE_QUAD
	var nt := idx.size() / 3
	var diag := {}        # welded longest edge -> first triangle with it
	var mate := PackedInt32Array()
	mate.resize(nt)
	mate.fill(-1)
	for k in nt:
		if out[k] != -1: continue
		var w := [wid[idx[k * 3]], wid[idx[k * 3 + 1]], wid[idx[k * 3 + 2]]]
		var best := -1.0
		var key := 0
		for e in 3:
			var a: int = w[e]
			var b: int = w[(e + 1) % 3]
			var l2 := wpos[a].distance_squared_to(wpos[b])
			if l2 > best:
				best = l2
				key = mini(a, b) * 16777216 + maxi(a, b)
		if best > lim2: continue
		var other: int = int(diag.get(key, -1))
		if other < 0:
			diag[key] = k
		elif mate[other] < 0:
			var n0 := (vl[idx[k * 3 + 1]] - vl[idx[k * 3]]).cross(vl[idx[k * 3 + 2]] - vl[idx[k * 3]])
			var n1 := (vl[idx[other * 3 + 1]] - vl[idx[other * 3]]).cross(vl[idx[other * 3 + 2]] - vl[idx[other * 3]])
			if n0.length_squared() > 1e-20 and n1.length_squared() > 1e-20 and absf(n0.normalized().dot(n1.normalized())) > 0.995:
				mate[k] = other
				mate[other] = k
	var wp := PackedInt32Array()    # the piece of each welded corner, found once
	wp.resize(wpos.size())
	wp.fill(-9)
	for k in nt:
		if (k & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
		if out[k] != -1: continue
		var tri: PackedInt32Array = PackedInt32Array([k]) if mate[k] < 0 else PackedInt32Array([k, mate[k]])
		var corners := PackedVector3Array()
		var big := false
		for q: int in tri:
			for j in 3:
				corners.append(vl[idx[q * 3 + j]])
		for i in corners.size():
			for j in range(i + 1, corners.size()):
				if corners[i].distance_squared_to(corners[j]) > lim2 * 2.0: big = true
		if big: continue      # a large face: the bisection tear as before
		if not pre.is_empty():
			var p_pre: int = pre[k]
			var mk: int = mate[k]
			if p_pre >= 0 and (mk < 0 or pre[mk] == p_pre):
				for q: int in tri:
					out[q] = p_pre
				if not proxy_hits.is_empty():
					proxy_hits[0] = proxy_hits[0] + tri.size()
				continue
		var pk := -9
		var whole := true
		for q: int in tri:
			for j in 3:
				var w: int = wid[idx[q * 3 + j]]
				if wp[w] == -9: wp[w] = _piece_at(plan, wpos[w])
				if pk == -9: pk = wp[w]
				elif wp[w] != pk: whole = false
		if not whole:
			var along := false
			if not calm.is_empty():
				for q: int in tri:
					if _along_break(calm, vl[idx[q * 3]], vl[idx[q * 3 + 1]], vl[idx[q * 3 + 2]]): along = true
			if along: continue    # a bulkhead along the break keeps the r8 path below (its whole-to-middle send failed the seam check)
			pk = SMALL_PART_DROP
		for q: int in tri:
			out[q] = pk


static func _uf_find(root: PackedInt32Array, i: int) -> int:
	while root[i] != i:
		root[i] = root[root[i]]
		i = root[i]
	return i


# Issue 2966 r8 (Neon look r7: five bands of black triangles across the bow's bulkhead): an inside face that lies along
# the break (a bulkhead or deck the tear runs through edgewise, found on the break's calm surface) crosses the wavy tear
# again and again, and every small triangle on the tear was dropped, so the wall was left in bands of holes. On such a
# face no triangle is dropped: each goes to the piece its middle lies in, so the wall parts in whole torn patches along
# the wave, the same as the plating (death_seam_check: no inside triangle outside its piece). -1: drop.
static func _inside_piece(plan: Dictionary, calm: Dictionary, vl: PackedVector3Array, vp: PackedInt32Array, a: int, b: int, c: int, interior: bool) -> int:
	if not calm.is_empty() and _along_break(calm, vl[a], vl[b], vl[c]):
		return _piece_at(plan, (vl[a] + vl[b] + vl[c]) / 3.0)
	if interior and _torn(plan, vl, vp, a, b, c): return -1
	return _piece_at(plan, (vl[a] + vl[b] + vl[c]) / 3.0)


# Issue 2966 r8: the plan with every break's waves taken out (the torn line's calm course), for faces along the break.
static func _calm_plan(plan: Dictionary) -> Dictionary:
	var calm := plan.duplicate()
	var breaks: Array = []
	var src_breaks: Array = plan["breaks"]
	for b: Dictionary in src_breaks:
		var c := b.duplicate()
		c["waves"] = []
		breaks.append(c)
	calm["breaks"] = breaks
	return calm


# True when a triangle lies close to a break and nearly in its surface (its normal within about 30 degrees of the
# break's), on the calm plan: the tear runs through it edgewise.
static func _along_break(calm: Dictionary, p0: Vector3, p1: Vector3, p2: Vector3) -> bool:
	var n := (p1 - p0).cross(p2 - p0)
	if n.length_squared() < 1e-20: return false
	n = n.normalized()
	var c := (p0 + p1 + p2) / 3.0
	var L := float(calm.get("L", 1.0))
	var best: Dictionary = {}
	var near := L * 0.03
	var calm_breaks: Array = calm["breaks"]
	for b: Dictionary in calm_breaks:
		var f := absf(_break_f(b, c))
		if f < near:
			near = f
			best = b
	if best.is_empty(): return false
	var h := L * 0.004
	var g := Vector3(_break_f(best, c + Vector3(h, 0, 0)) - _break_f(best, c - Vector3(h, 0, 0)),
		_break_f(best, c + Vector3(0, h, 0)) - _break_f(best, c - Vector3(0, h, 0)),
		_break_f(best, c + Vector3(0, 0, h)) - _break_f(best, c - Vector3(0, 0, h)))
	if g.length_squared() < 1e-20: return false
	return absf(g.normalized().dot(n)) > 0.87


# An inside triangle still across the tear at the finest split (its corners on different pieces): the strip the tear
# runs through is blown away, so no corner of an inside panel stands past its own piece's torn line.
static func _torn(plan: Dictionary, vl: PackedVector3Array, vp: PackedInt32Array, a: int, b: int, c: int) -> bool:
	for i: int in [a, b, c]:
		if vp[i] == -9: vp[i] = _piece_at(plan, vl[i])
	return vp[a] != vp[b] or vp[b] != vp[c]


static var cut_serial := false   # issue 1232: the one-thread cut, for fx/test/cold_kill_check.gd to compare against

# Issue 1279: Jolt's physics jobs use the same high-priority lanes. Reserve two beyond the low-priority cap across
# all cuts, including cuts from another battle. The mutex only guards the count. A cut that finds no room works
# on its own low-priority worker, which the budget already accounts for.
static var _lane_budget_lock := Mutex.new()
static var _lanes_in_use := 0
static var _cut_helper_lock := Mutex.new()
static var _cut_helper_ids: Array[int] = []   # not GPU: only worker task IDs
static var _cut_helper_work := {}   # not GPU: integer work-item counts by batch label


static func _cut_lane_budget() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	var ratio := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))
	var low := clampi(int(threads * ratio), 1, maxi(threads - 1, 1))
	return maxi(threads - 2 - low, 0)


static func cut_lanes(work: int) -> int:
	return mini(_cut_lane_budget(), work)


static func _reserve_cut_lanes(work: int, share_lanes: bool) -> int:
	var total := _cut_lane_budget()
	var limit := mini(work, (total + 1) / 2 if share_lanes else total)
	_lane_budget_lock.lock()
	var lanes := mini(limit, maxi(total - _lanes_in_use, 0))
	_lanes_in_use += lanes
	_lane_budget_lock.unlock()
	return lanes


class CutBatch extends RefCounted:
	var next := 0
	var lock := Mutex.new()
	var closed := false
	var helpers := 0
	var helper_items := 0

	func help(work: Callable, count: int) -> void:
		lock.lock()
		if closed:
			lock.unlock()
			return
		helpers += 1
		lock.unlock()
		run(work, count, true)
		lock.lock()
		helpers -= 1
		lock.unlock()

	func run(work: Callable, count: int, is_helper := false) -> void:
		while true:
			lock.lock()
			var i := next
			next += 1
			if is_helper and i < count:
				helper_items += 1
			lock.unlock()
			if i >= count:
				return
			work.call(i)

	func close() -> void:
		lock.lock()
		closed = true
		while helpers > 0:
			lock.unlock()
			OS.delay_usec(1000)
			lock.lock()
		lock.unlock()


# The FX reaper takes ownership of these IDs on the main thread, including at quit.
static func take_cut_helper_ids() -> Variant:
	_cut_helper_lock.lock()
	if _cut_helper_ids.is_empty():
		_cut_helper_lock.unlock()
		return null
	var ids := _cut_helper_ids
	_cut_helper_ids = []
	_cut_helper_lock.unlock()
	return ids


# Returns and clears counts of batch work items actually completed on helper lanes (by batch label).
static func take_cut_helper_work() -> Dictionary:
	_cut_helper_lock.lock()
	var out := _cut_helper_work
	_cut_helper_work = {}
	_cut_helper_lock.unlock()
	return out


static func _run_cut_batch(work: Callable, count: int, lanes: int, label: String) -> void:
	# A task join inside Godot's pool can run queued low-priority work on this stack, bypassing its cap.
	# The parent claims work too. Once all items are claimed, wait only for helpers already running.
	var batch := CutBatch.new()
	# Keep the batch alive in queued callables so late helpers can still see it is closed.
	var help := func() -> void: batch.help(work, count)
	var jobs: Array[int] = []
	for i in mini(lanes, count - 1):
		jobs.append(WorkerThreadPool.add_task(help, true, label))
	batch.run(work, count)
	batch.close()
	# Even a helper that returns without taking work needs its task ID collected by Godot.
	_cut_helper_lock.lock()
	_cut_helper_ids.append_array(jobs)
	if batch.helper_items > 0:
		_cut_helper_work[label] = int(_cut_helper_work.get(label, 0)) + batch.helper_items
	_cut_helper_lock.unlock()
	_lane_budget_lock.lock()
	_lanes_in_use -= lanes
	_lane_budget_lock.unlock()


# Hull parts and debris sources share the cutter's budget and main-thread reaper.
# With no spare lanes the parent runs every item itself.
static func run_load_batch(work: Callable, count: int, label: String) -> void:
	var lanes := _reserve_cut_lanes(count - 1, true)
	_run_cut_batch(work, count, lanes, label)


# Issue 3499: Godot 4.7.2's GDScript VM caches OPCODE_OPERATOR signatures into shared bytecode without atomic
# ordering across threads. Worker-reachable cut and seal functions avoid `!= null`, `== null`, `not <Object>`,
# `not <Variant>`, and untyped binary operators so every operator compiles to the static OPCODE_OPERATOR_VALIDATED path.
static func _cut(job: Dictionary, abort: CutAbort = null, share_lanes := false, progress: CutWork = null) -> Array:
	if not is_same(abort, null) and abort.cancelled(): return []
	var seeds: PackedVector3Array = job["seeds"]
	var plan: Dictionary = job.get("plan", {})
	var warp: Array = job.get("warp", [])
	var ns := seeds.size()
	var n_main := ns
	if not plan.is_empty():
		n_main = int(plan["n_main"])
		ns = n_main + int(plan["n_frag"])
	var pieces: Array = _blank_pieces(job, plan, ns, n_main)
	# Issue 1232: each surface is cut on its own worker, then merged in surface order, so the pieces match a one-thread
	# cut. A16's headless cut was 2.8 s, about 1 s of it one plating surface cut after all the others; on the PC it was
	# 5.4 s, longer than a capital's 2.67 s death, so a kill before the cut was ready lost its pieces.
	var surfs: Array = job["surfs"]
	# Direct calls are serial references. A worker's owner arms the main-thread FX reaper before submitting it.
	# Godot reports a group item through get_caller_group_id() only, even inside another task.
	var worker := WorkerThreadPool.get_caller_task_id() >= 0 or WorkerThreadPool.get_caller_group_id() >= 0
	var parallel := not cut_serial and worker and (is_same(progress, null) or progress.use_helpers)
	var lanes := 0
	var parallel_surfaces := parallel and (not plan.is_empty() or HULL.cold_load4())
	if parallel_surfaces and surfs.size() > 1:
		# Leave capacity for block work only when there is a dense surface.
		var share := share_lanes
		for sd: Dictionary in surfs:
			var arrays: Array = sd["arrays"]
			var idx: Variant = arrays[Mesh.ARRAY_INDEX]
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() >= CUT_BLOCK_TRIS * 6:
				share = true
				break
			var verts: Variant = arrays[Mesh.ARRAY_VERTEX]
			var nonindexed := is_same(idx, null) or (idx is PackedInt32Array and (idx as PackedInt32Array).is_empty())
			if nonindexed and verts is PackedVector3Array and (verts as PackedVector3Array).size() >= CUT_BLOCK_TRIS * 6:
				share = true
				break
		lanes = _reserve_cut_lanes(surfs.size() - 1, share)
	if lanes == 0:
		for sd: Dictionary in surfs:
			if not is_same(abort, null) and abort.cancelled(): return []
			_cut_surface(job, sd, pieces, ns, plan, warp, seeds, abort, progress, parallel_surfaces)
	else:
		var parts: Array = []
		for i in surfs.size():
			parts.append({"pieces": _blank_pieces(job, plan, ns, n_main)})
		_run_cut_batch(func(i: int) -> void:
			var sd_i: Dictionary = surfs[i]
			var part_i: Dictionary = parts[i]
			var part_pieces: Array = part_i["pieces"]
			_cut_surface(job, sd_i, part_pieces, ns, plan, warp, seeds, abort, progress, parallel_surfaces),
			surfs.size(), lanes, "death cut surfaces")
		for part: Dictionary in parts:
			if not is_same(abort, null) and abort.cancelled(): return []
			var own: Array = part["pieces"]
			for c in ns:
				var src: Dictionary = own[c]
				var src_surfs: Array = src["surfs"]
				if src_surfs.is_empty(): continue
				var pc: Dictionary = pieces[c]
				var pc_surfs: Array = pc["surfs"]
				pc_surfs.append_array(src_surfs)
				pc["n"] = int(pc["n"]) + int(src["n"])
				var pts: PackedVector3Array = pc["pts"]
				var src_pts: PackedVector3Array = src["pts"]
				pts.append_array(src_pts)
				pc["pts"] = pts
				_append_edge_sites(pc, src["edge"])
	# each piece seals its own boundary loops (no shared state), so the pieces seal side by side too
	if not is_same(abort, null) and abort.cancelled(): return []
	if not is_same(progress, null):
		progress.set_stage("seal")
	# Read-only fit reference, including the plating taken away by the cut. A piece on its own can have
	# gaps on both sides of a narrow shelf, so its shell alone cannot tell an inside point from an outside one.
	# On dense closed hulls the fit reference and the edge weld are
	# independent. Give them the same lane budget. Open bays must capture
	# the reference before polishing mutates any surfaces.
	var has_open_bay_skin: bool = job.has("wreck_skin") or (not pieces.is_empty() and (pieces[0] as Dictionary).has("wreck_skin"))
	var authored := bool(job.get("authored", false))
	var overlap := authored and parallel and not has_open_bay_skin and pieces.size() > 1
	var envelope_start := Time.get_ticks_usec()
	var envelope: TriangleMesh = _section_envelope(pieces, abort) if authored and not overlap else null
	var seal_start := Time.get_ticks_usec()
	if not is_same(progress, null):
		progress.envelope_usec = seal_start - envelope_start
	var cut_faction: String = str(job.get("faction", ""))
	if has_open_bay_skin and (cut_faction == "sunward" or cut_faction == "meridian") and not plan.is_empty():
		# Issue 2966 / 4103 polish: trim protruding thin slivers, cull floating orphan shards, and fracture/bend exposed
		# interior decks and bulkheads inward along the break planes and bite crater rim.
		var frag_skin := PackedVector3Array()
		for fi: int in pieces.size():
			var fpc: Dictionary = pieces[fi]
			if bool(fpc.get("frag", false)):
				_open_bay_append_skin(fpc, frag_skin, abort)
		var polish_pis := PackedInt32Array()
		for pi: int in pieces.size():
			var pc_item: Dictionary = pieces[pi]
			if not bool(pc_item.get("frag", false)):
				polish_pis.append(pi)
		var polish_lanes := _reserve_cut_lanes(polish_pis.size(), share_lanes) if parallel and polish_pis.size() > 1 else 0
		if polish_lanes == 0:
			for pi_idx: int in polish_pis.size():
				if not is_same(abort, null) and abort.cancelled(): return []
				var pc_item: Dictionary = pieces[polish_pis[pi_idx]]
				var pfaces := PackedVector3Array()
				_open_bay_append_skin(pc_item, pfaces, abort)
				pfaces.append_array(frag_skin)
				var piece_tm: TriangleMesh = _section_trimesh(pfaces)
				_polish_open_bay_piece(pc_item, plan, piece_tm, abort)
		else:
			_run_cut_batch(func(i: int) -> void:
				var pc_item: Dictionary = pieces[polish_pis[i]]
				var pfaces := PackedVector3Array()
				_open_bay_append_skin(pc_item, pfaces, abort)
				pfaces.append_array(frag_skin)
				var piece_tm: TriangleMesh = _section_trimesh(pfaces)
				_polish_open_bay_piece(pc_item, plan, piece_tm, abort),
				polish_pis.size(), polish_lanes, "death cut open-bay polish")
		if not is_same(abort, null) and abort.cancelled(): return []
		if cut_faction == "meridian":
			_breach_internal_end_caps(pieces, plan, envelope, abort, parallel, share_lanes)
			if not is_same(abort, null) and abort.cancelled(): return []
	# issue 2425: first every piece finds its boundary edges, then a loop is capped only when the cut made it: a cut edge
	# borders two pieces, while a rim the source mesh already had open (a dieted plate's underside, a nozzle mouth) borders
	# one. Only boundary edges are counted, so this costs next to nothing beside the seal itself.
	lanes = _reserve_cut_lanes(pieces.size(), share_lanes) if parallel and pieces.size() > 1 else 0
	if lanes == 0:
		if overlap:
			envelope = _section_envelope(pieces, abort)
		for pc: Dictionary in pieces:
			if not is_same(abort, null) and abort.cancelled(): return []
			_seal_edges(pc, abort)
	elif overlap:
		# The edge workers write piece dictionaries. Share only their
		# immutable surface arrays with the envelope builder.
		var shells: Array = []
		for pc: Dictionary in pieces:
			shells.append({"surfs": pc["surfs"]})
		var fitted: Array[TriangleMesh] = [null]
		_run_cut_batch(func(i: int) -> void:
			if i == 0:
				var start := Time.get_ticks_usec()
				fitted[0] = _section_envelope(shells, abort)
				if not is_same(progress, null):
					progress.envelope_usec = Time.get_ticks_usec() - start
			else:
				_seal_edges(pieces[i - 1], abort), pieces.size() + 1, lanes, "death cut edges")
		envelope = fitted[0]
	else:
		_run_cut_batch(func(i: int) -> void:
			var pc_i: Dictionary = pieces[i]
			_seal_edges(pc_i, abort), pieces.size(), lanes, "death cut edges")
	if not is_same(abort, null) and abort.cancelled(): return []
	# The edge batch handed its lanes back, so the loops reserve their own (Artoo on PR 2427).
	lanes = _reserve_cut_lanes(pieces.size(), share_lanes) if parallel and pieces.size() > 1 else 0
	var sides := {}
	for pc: Dictionary in pieces:
		var seal: Dictionary = pc.get("_seal", {})
		var ends: Dictionary = seal.get("ends", {})
		for key: AABB in ends.values():
			sides[key] = int(sides.get(key, 0)) + 1
	if bool(job.get("seam_tell", false)): _trace_tell(pieces)
	if lanes == 0:
		for pc: Dictionary in pieces:
			if not is_same(abort, null) and abort.cancelled(): return []
			_seal_loops(pc, abort, envelope, sides)
	else:
		_run_cut_batch(func(i: int) -> void:
			var pc_i: Dictionary = pieces[i]
			_seal_loops(pc_i, abort, envelope, sides), pieces.size(), lanes, "death cut seals")
	if not is_same(progress, null):
		progress.seal_usec = Time.get_ticks_usec() - seal_start
	return pieces


static func _trace_tell(pieces: Array) -> void:
	if pieces.is_empty(): return
	var seen := {}
	var edges := PackedVector3Array()
	var pc0: Dictionary = pieces[0]
	var grid := maxf(float(pc0["L"]) * 0.000001, 0.000001)
	for i in pieces.size():
		var pc: Dictionary = pieces[i]
		var seal: Dictionary = pc.get("_seal", {})
		var all_edges: Dictionary = seal.get("edges", {})
		var ends: Dictionary = seal.get("ends", {})
		var pc_surfs: Array = pc["surfs"]
		var skin_only: bool = pc_surfs.any(func(sd: Dictionary) -> bool: return bool(sd.get("skin", false)))
		for id: Vector2i in all_edges:
			var ref: Vector3i = all_edges[id]
			var sd: Dictionary = pc_surfs[ref.x]
			if sd.has("joint_face") or bool(sd.get("interior", false)) or (skin_only and not bool(sd.get("skin", false))):
				continue
			var edge: AABB = ends[id]   # _seal_edges stores the two snapped endpoints in position and size.
			if not seen.has(edge):
				seen[edge] = i
			else:
				var prev := int(seen[edge])
				if prev >= 0 and prev != i:
					edges.append(edge.position * grid)
					edges.append(edge.size * grid)
					seen[edge] = -1
	# Defer ArrayMesh creation to the main thread (_show_exact_tell) so concurrent worker cuts
	# never race Godot's headless DummyMeshStorage RID_Owner.
	pc0["tell_edges"] = edges
	pc0["tell_arrays"] = PILOT.seam_arrays(edges)


static func _blank_pieces(job: Dictionary, plan: Dictionary, ns: int, n_main: int) -> Array:
	var pieces: Array = []
	var job_L: float = float(job.get("L", 1.0))
	var ws_val: float = float(job.get("wreck_skin", 0.0)) if job.has("wreck_skin") else 0.0
	if ws_val <= 0.0 and str(job.get("faction", "")) == "sunward" and bool(job.get("authored", false)):
		var jsurfs: Array = job.get("surfs", [])
		for sd_ws: Dictionary in jsurfs:
			if bool(sd_ws.get("interior", false)) and not sd_ws.has("joint_face") and not bool(sd_ws.get("room_finish", false)):
				ws_val = 0.011 * job_L
				break
	for c in ns:
		var pc: Dictionary = {"surfs": [], "pts": PackedVector3Array(), "edge": PackedVector3Array(), "n": 0, "organic": bool(job.get("organic", false)),
			"cap_kind": int(job.get("cap_kind", CAP_FLESH if bool(job.get("organic", false)) else CAP_METAL)),
			"ragged": bool(job.get("ragged", false)), "frag": c >= n_main, "scorch": plan.get("scorch", []), "plan": plan, "authored": bool(job.get("authored", false)),
			"faction": str(job.get("faction", "")), "L": job_L}
		if ws_val > 0.0:
			pc["wreck_skin"] = ws_val
			pc["cut_uv_scale"] = job.get("cut_uv_scale", _section_texel_scale(job_L))
		if bool(job.get("small_open_bay", false)):
			pc["small_open_bay"] = true
		pieces.append(pc)
	return pieces


# Reuse the piece packer without its fracture classifier or the procedural seal.
# All reads are from the settled wound snapshot, including new edge indices.
static func _split_labels(job: Dictionary, abort: CutAbort = null, helpers := false, share_lanes := false) -> Array:
	var labels: Dictionary = job["labels"]
	var plan: Dictionary = labels["plan"]
	var ns := int(plan["n_main"])
	var pieces := _blank_pieces(job, plan, ns, ns)
	var piece: PackedInt32Array = labels["piece"]
	var seeds: PackedVector3Array = labels["seeds"]
	var cancelled := abort.cancelled if not is_same(abort, null) else Callable()
	var job_surfs: Array = job["surfs"]
	var label_faces: Array = labels["faces"]
	var surfs: Array = job_surfs + label_faces
	var parallel := helpers and not cut_serial and WorkerThreadPool.get_caller_task_id() >= 0 and surfs.size() > 1
	var lanes := _reserve_cut_lanes(surfs.size() - 1, share_lanes) if parallel else 0
	if lanes == 0:
		for sd: Dictionary in surfs:
			if not _label_surface(job, sd, pieces, piece, seeds, abort, cancelled): return []
	else:
		var parts: Array = []
		for i in surfs.size():
			parts.append({"pieces": _blank_pieces(job, plan, ns, ns), "ok": false})
		_run_cut_batch(func(i: int) -> void:
			var part: Dictionary = parts[i]
			var sd_i: Dictionary = surfs[i]
			var part_pieces: Array = part["pieces"]
			part["ok"] = _label_surface(job, sd_i, part_pieces, piece, seeds, abort, cancelled),
			surfs.size(), lanes, "death label surfaces")
		# Merge in the original surface order, regardless of which worker finished first.
		for part: Dictionary in parts:
			if not bool(part["ok"]) or (not is_same(abort, null) and abort.cancelled()): return []
			var part_pieces: Array = part["pieces"]
			for i in ns:
				var from: Dictionary = part_pieces[i]
				if int(from["n"]) == 0: continue
				var dst: Dictionary = pieces[i]
				var dst_surfs: Array = dst["surfs"]
				var from_surfs: Array = from["surfs"]
				dst_surfs.append_array(from_surfs)
				var pts: PackedVector3Array = dst["pts"]
				var from_pts: PackedVector3Array = from["pts"]
				pts.append_array(from_pts)
				dst["pts"] = pts
				dst["n"] = int(dst["n"]) + int(from["n"])
	var lbl_faction: String = str(job.get("faction", ""))
	if lbl_faction == "sunward" or (lbl_faction == "meridian" and job.has("wreck_skin")):
		_sunward_jagged_label_damage(pieces, plan, float(job.get("L", 1.0)), abort)
		if not is_same(abort, null) and abort.cancelled(): return []
	var groups: Array = labels["groups"]
	var label_rooms: Array = labels["rooms"]
	for i in pieces.size():
		if not is_same(abort, null) and abort.cancelled(): return []
		var pc: Dictionary = pieces[i]
		var pc_surfs: Array = pc["surfs"]
		if not pc_surfs.any(func(sd: Dictionary) -> bool: return bool(sd["skin"])):
			return []
		pc["segments"] = groups[i]
		pc["rooms"] = label_rooms.filter(func(r: Dictionary) -> bool: return piece[int(r["segment"])] == i)
		var span := AABB()
		var first := true
		var lip := PackedVector3Array()
		var lips := {}
		var scorch: Array = []
		for sd: Dictionary in pc_surfs:
			var s_arr: Array = sd["arrays"]
			var verts: PackedVector3Array = s_arr[Mesh.ARRAY_VERTEX]
			for v in verts:
				span = AABB(v, Vector3.ZERO) if first else span.expand(v)
				first = false
			if not sd.has("joint_face"): continue
			# These are indexed, surviving wall vertices, not the original strip behind the wound.
			var rim := _label_rim(s_arr)
			lip.append_array(rim)
			var key := Vector2i(int(sd["joint"]), int(sd["other_piece"]))
			var sites: PackedVector3Array = lips.get(key, PackedVector3Array())
			sites.append_array(rim)
			lips[key] = sites
			var radius := float(labels["scorch_r"])
			for k in range(0, rim.size(), maxi(1, ceili(float(rim.size()) / 4.0))):
				var p := rim[k]
				scorch.append(Vector4(p.x, p.y, p.z, radius))
		pc["lip"] = lip
		pc["edge"] = lip
		pc["label_lips"] = lips
		# The exterior shader takes eight marks. Sample across all the opened faces, not just the first.
		var stride := maxi(1, ceili(float(scorch.size()) / 8.0))
		var pc_scorch: Array = []
		for k in range(0, scorch.size(), stride):
			pc_scorch.append(scorch[k])
		pc["scorch"] = pc_scorch
		pc["section_scale"] = span.size.length()
	return pieces


static func _label_surface(job: Dictionary, sd: Dictionary, pieces: Array, piece: PackedInt32Array,
		seeds: PackedVector3Array, abort: CutAbort, cancelled: Callable) -> bool:
	if not is_same(abort, null) and abort.cancelled(): return false
	var row := sd.duplicate()
	if sd.has("joint_face"):
		var labels: Dictionary = job["labels"]
		row["open_wounds"] = labels["wounds"]
	if sd.has("owner"):
		var owner := int(sd["owner"])
		if owner < 0 or owner >= piece.size(): return false
		row["whole_piece"] = piece[owner]
	if not row.has("whole_piece"):
		var sd_arr: Array = sd["arrays"]
		var sd_fmt := int(sd["fmt"])
		var ids := LABELS.triangles(sd_arr, sd_fmt, piece, cancelled)
		if ids.is_empty(): return false
		row["label_pieces"] = ids
	_cut_surface(job, row, pieces, pieces.size(), {}, [], seeds, abort)
	return true


static func _label_rim(arrays: Array) -> PackedVector3Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: Variant = arrays[Mesh.ARRAY_COLOR]
	var rim := PackedVector3Array()
	if colors is PackedColorArray:
		var col: PackedColorArray = colors
		if col.size() == verts.size():
			for i in verts.size():
				if col[i].g > 0.9: rim.append(verts[i])
	if rim.is_empty(): rim = verts
	var samples := PackedVector3Array()
	for i in range(0, rim.size(), maxi(1, ceili(float(rim.size()) / 128.0))):
		samples.append(rim[i])
	return samples


# Cut holes have a radial outline <= 1.30 R, or a square of half-width <= 1.10 R.
# With the 0.08 R lip allowance even a square corner is within 1.67 R.
class LinerWound:
	var mark: BREACH.Ent
	var inner: float
	var outer: float
	var radius2: float

	func _init(e: BREACH.Ent) -> void:
		mark = e
		inner = maxf(e.cut, e.R * 1.1)
		outer = e.R * 0.8 + e.depth
		var height := maxf(inner, outer)
		radius2 = 4.0 * e.R * e.R + height * height

	func contains(point: Vector3) -> bool:
		var d := point - mark.c
		if d.length_squared() > radius2: return false
		var h := d.dot(mark.n)
		return h >= -inner and h <= outer and mark.edge(d.dot(mark.t1), d.dot(mark.t2)) < mark.R * 0.08


# Refinement owns its midpoint map and cap. Only the finished index stream can be partitioned.
const CUT_BLOCK_TRIS := 16384


static func _classify_block(begin: int, end: int, idx: PackedInt32Array, vl: PackedVector3Array,
		tri_piece: PackedInt32Array, pre: PackedInt32Array, whole_piece: int, flip: bool, labelled: bool,
		open_wounds: Array, is_sunward_liner: bool, liners: Array[LinerWound], plan: Dictionary,
		warp: Array, seeds: PackedVector3Array, pieces: Array, abort: CutAbort) -> Dictionary:
	var ns := pieces.size()
	var n_main_cut := int(plan.get("n_main", ns))
	var needs_center := (not labelled and tri_piece.is_empty()) or not open_wounds.is_empty()
	var collect_edge := not labelled and plan.is_empty()
	var proxy_assigned_tris := 0
	var buckets: Array[PackedInt32Array] = []
	var edges: Array[PackedVector3Array] = []
	for c in ns:
		buckets.append(PackedInt32Array())
		if collect_edge:
			edges.append(PackedVector3Array())
	for t in range(begin * 3, end * 3, 3):
		if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return {}
		var a := idx[t]
		var b := idx[t + 1]
		var cc := idx[t + 2]
		var q := (vl[a] + vl[b] + vl[cc]) / 3.0 if needs_center else Vector3.ZERO
		# A baked strip or inner hull liner must not put a wall across an existing breach.
		if not open_wounds.is_empty():
			if is_sunward_liner:
				var cut_by_wound := false
				for wound: LinerWound in liners:
					if wound.contains(q) or wound.contains(vl[a]) or wound.contains(vl[b]) or wound.contains(vl[cc]):
						cut_by_wound = true
						break
				if cut_by_wound:
					continue
			elif BREACH.removed_by(q, open_wounds) >= 0 or BREACH.removed_by(vl[a], open_wounds) >= 0 \
					or BREACH.removed_by(vl[b], open_wounds) >= 0 or BREACH.removed_by(vl[cc], open_wounds) >= 0:
				continue
		var best := 0
		var bd := 1e18
		var bd2 := 1e18
		if whole_piece >= 0:
			best = whole_piece
		elif not tri_piece.is_empty():
			best = tri_piece[t / 3]
			if best == DEFER_PIECE and not labelled:
				best = _piece_at(plan, (vl[a] + vl[b] + vl[cc]) / 3.0)
			if best < 0: continue
		elif not plan.is_empty():
			var pk_pre: int = pre[t / 3] if not pre.is_empty() else -1
			if pk_pre >= 0:
				proxy_assigned_tris += 1
			best = pk_pre if pk_pre >= 0 else _piece_at(plan, q)
		else:
			# issue 484: a Chorus rupture tears along warped lines, not flat Voronoi planes
			var qw: Vector3 = q
			if not warp.is_empty(): qw = q + Vector3(1.0, 0.4, 0.6) * _wave_sum(warp, q)
			for c in ns:
				var dd := qw.distance_squared_to(seeds[c])
				if dd < bd:
					bd2 = bd
					bd = dd
					best = c
				elif dd < bd2:
					bd2 = dd
		if is_sunward_liner and best >= n_main_cut:
			continue
		buckets[best].append(a)
		buckets[best].append(cc if flip else b)
		buckets[best].append(b if flip else cc)
		# Issue 4051: collect up to 64 edge sites per block locally so parallel blocks and surfaces merge in exact serial order.
		if collect_edge and sqrt(bd2) - sqrt(bd) < 0.6:
			var e_arr: PackedVector3Array = edges[best]
			if e_arr.size() < 64:
				e_arr.append(q)
				edges[best] = e_arr
	return {"buckets": buckets, "hits": proxy_assigned_tris, "edges": edges}


# Merge in source order at both block and surface boundaries. A piece only uses the first 64 sites.
static func _append_edge_sites(piece: Dictionary, sites: PackedVector3Array) -> void:
	if sites.is_empty():
		return
	var edge: PackedVector3Array = piece["edge"]
	var room := 64 - edge.size()
	if room > 0:
		edge.append_array(sites if sites.size() <= room else sites.slice(0, room))
		piece["edge"] = edge


# One surface of the hull, cut into the given pieces.
static func _cut_surface(job: Dictionary, sd: Dictionary, pieces: Array, ns: int, plan: Dictionary, warp: Array, seeds: PackedVector3Array, abort: CutAbort, progress: CutWork = null, helpers := false) -> void:
	if not is_same(abort, null) and abort.cancelled(): return
	var start := Time.get_ticks_usec()
	var proxy_assigned_tris := 0
	var arr: Array = sd["arrays"]
	var xf: Transform3D = sd["xf"]
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var vl := xf * v
	# a mirrored hull (negative determinant) turns its triangles inside out: flip the winding back
	var flip := xf.basis.determinant() < 0.0
	var section: bool = bool(sd.get("interior", false)) and str(job.get("faction", "")) != "chorus" and not bool(job.get("organic", false))
	var normal_basis := xf.basis.inverse().transposed() if section else xf.basis
	var idx := PackedInt32Array()
	if arr[Mesh.ARRAY_INDEX] is PackedInt32Array and not (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
		idx = arr[Mesh.ARRAY_INDEX]
	else:
		idx.resize(v.size())
		for i in v.size():
			idx[i] = i
	# issue 600: where each triangle goes. A turret's turning mesh rides whole with the piece under its pivot; an
	# authored hull's triangles that cross a tear are split along it first (_refine), so no deck, bulkhead or plate is
	# left whole across a break; a machine's triangles go with its own piece (_piece_at).
	var tri_piece: PackedInt32Array = sd.get("label_pieces", PackedInt32Array())
	var whole_piece := int(sd.get("whole_piece", -1))
	var open_wounds: Array = sd.get("open_wounds", [])
	var surf_faction: String = str(job.get("faction", ""))
	var open_bay_faction: bool = surf_faction == "sunward" or surf_faction == "meridian"
	var is_sunward_liner: bool = bool(sd.get("room_finish", false)) and open_bay_faction and not sd.has("joint_face")
	if is_sunward_liner and open_wounds.is_empty() and job.has("open_wounds"):
		open_wounds = job["open_wounds"]
	var labelled := not tri_piece.is_empty() or whole_piece >= 0
	var route_plan := plan
	var nv: int = v.size()
	if not plan.is_empty():
		if sd.has("anchor"):
			tri_piece.resize(idx.size() / 3)
			var anchor: Vector3 = sd["anchor"]
			tri_piece.fill(_piece_at(plan, anchor))
		elif bool(job.get("authored", false)):
			var inside := bool(sd.get("interior", false))
			# the plating and the insides follow the tear; a machine's box holds only on the parts surfaces
			var sp: Dictionary = plan
			var has_ws: bool = job.has("wreck_skin") or (not pieces.is_empty() and (pieces[0] as Dictionary).has("wreck_skin"))
			# Issue 2966 r3 / 4103: keep bite and chip cutting active on the untextured inner hull liner (_inside_skin,
			# room_finish == true) so it tears open with the outer armor instead of sealing the bite as a flat slab.
			var sunward_open_bay: bool = inside and not is_sunward_liner and has_ws and open_bay_faction
			if ((inside or bool(sd.get("skin", false))) and plan.has("mach")) or sunward_open_bay:
				sp = plan.duplicate()
				sp.erase("mach")
				if sunward_open_bay:
					# Issue 2966 / 4103 polish: detached bite and chip armor chunks fly off as hull plate only,
					# never ripping intact floating room boxes or thin wall slivers into empty air.
					sp["bite"] = {}
					sp["chips"] = {}
			# Issue 2966 r8 / 4103: whole-part and whole-quad open-bay tearing for Sunward and Meridian.
			var whole_f: bool = open_bay_faction
			var pre_margin: float = maxf(float(plan["L"]) * SMALL_PART_WELD, 1e-6) * 2.0 if inside and whole_f else 0.0
			var pre_rf: PackedInt32Array = PROXY.plan_pieces(vl, idx, sp, _piece_at, pre_margin)
			var defer_skin := helpers and not inside and not labelled and idx.size() / 3 >= CUT_BLOCK_TRIS * 2
			route_plan = sp
			var rf := _refine(sp, vl, arr, idx, float(plan["L"]) * (REFINE_EPS if inside else REFINE_EPS_SKIN), inside, abort, whole_f, pre_rf, defer_skin)
			if rf.is_empty(): return
			proxy_assigned_tris += int(rf.get("proxy_assigned", 0))
			vl = rf["vl"]
			arr = rf["arr"]
			idx = rf["idx"]
			tri_piece = rf["piece"]
			nv = vl.size()
	var classify_start := Time.get_ticks_usec()
	var liners: Array[LinerWound] = []
	if is_sunward_liner:
		for e: BREACH.Ent in open_wounds:
			if e.has_cut(): liners.append(LinerWound.new(e))
	var pre: PackedInt32Array = PROXY.plan_pieces(vl, idx, plan, _piece_at) if not plan.is_empty() and tri_piece.is_empty() and whole_piece < 0 else PackedInt32Array()
	var nt := idx.size() / 3
	var blocks := ceili(float(nt) / CUT_BLOCK_TRIS) if helpers and not labelled and nt >= CUT_BLOCK_TRIS * 2 else 1
	var lanes := _reserve_cut_lanes(blocks - 1, true) if blocks > 1 else 0
	var buckets: Array[PackedInt32Array] = []
	var collect_edge := not labelled and route_plan.is_empty()
	if lanes > 0:
		var results: Array[Dictionary] = []
		results.resize(blocks)
		_run_cut_batch(func(k: int) -> void:
			results[k] = _classify_block(k * CUT_BLOCK_TRIS, mini((k + 1) * CUT_BLOCK_TRIS, nt), idx, vl,
				tri_piece, pre, whole_piece, flip, labelled, open_wounds, is_sunward_liner, liners, route_plan, warp, seeds, pieces, abort),
			blocks, lanes, "death cut triangles")
		# Preserve triangle order and edge-site order within each piece across block seams.
		for row: Dictionary in results:
			if row.is_empty() or (not is_same(abort, null) and abort.cancelled()): return
			proxy_assigned_tris += int(row["hits"])
			var local: Array[PackedInt32Array] = row["buckets"]
			if buckets.is_empty():
				buckets = local
			else:
				for c in ns:
					buckets[c].append_array(local[c])
			if collect_edge:
				var row_edges: Array[PackedVector3Array] = row["edges"]
				for c in ns:
					_append_edge_sites(pieces[c], row_edges[c])
	else:
		var row := _classify_block(0, nt, idx, vl, tri_piece, pre, whole_piece, flip, labelled,
			open_wounds, is_sunward_liner, liners, route_plan, warp, seeds, pieces, abort)
		if row.is_empty(): return
		buckets = row["buckets"]
		proxy_assigned_tris += int(row["hits"])
		if collect_edge:
			var row_edges: Array[PackedVector3Array] = row["edges"]
			for c in ns:
				_append_edge_sites(pieces[c], row_edges[c])

	var pack_start := Time.get_ticks_usec()
	# 0 = untouched, -1 = transformed in a previous piece, positive = this piece's index + 1.
	var remap := PackedInt32Array()
	remap.resize(nv)
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv:
		normals = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4:
		tangents = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
	for c in ns:
		if not is_same(abort, null) and abort.cancelled(): return
		var tri: PackedInt32Array = buckets[c]
		if tri.is_empty():
			continue
		var order := PackedInt32Array()
		var nidx := PackedInt32Array()
		nidx.resize(tri.size())
		for i in tri.size():
			if (i & 8191) == 0 and not is_same(abort, null) and abort.cancelled(): return
			var o := tri[i]
			var m := remap[o]
			if m <= 0:
				if m == 0:
					if not normals.is_empty():
						normals[o] = (normal_basis * normals[o]).normalized()
					if not tangents.is_empty():
						var base := o * 4
						var tv := (xf.basis * Vector3(tangents[base], tangents[base + 1], tangents[base + 2])).normalized()
						tangents[base] = tv.x
						tangents[base + 1] = tv.y
						tangents[base + 2] = tv.z
						if section and flip: tangents[base + 3] = -tangents[base + 3]
				order.append(o)
				m = order.size()
				remap[o] = m
			nidx[i] = m - 1
		var na: Array = []
		na.resize(Mesh.ARRAY_MAX)
		var pv := PackedVector3Array()
		pv.resize(order.size())
		for i in order.size():
			var o := order[i]
			pv[i] = vl[o]
			remap[o] = -1
		na[Mesh.ARRAY_VERTEX] = pv
		if not normals.is_empty():
			var dn := PackedVector3Array()
			dn.resize(order.size())
			for i in order.size():
				dn[i] = normals[order[i]]
			na[Mesh.ARRAY_NORMAL] = dn
		if not tangents.is_empty():
			var dt := PackedFloat32Array()
			dt.resize(order.size() * 4)
			for i in order.size():
				var o4 := order[i] * 4
				dt[i * 4] = tangents[o4]
				dt[i * 4 + 1] = tangents[o4 + 1]
				dt[i * 4 + 2] = tangents[o4 + 2]
				dt[i * 4 + 3] = tangents[o4 + 3]
			na[Mesh.ARRAY_TANGENT] = dt
		for key: int in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
			if arr[key] is PackedVector2Array and (arr[key] as PackedVector2Array).size() == nv:
				var s2: PackedVector2Array = arr[key]
				var d2 := PackedVector2Array()
				d2.resize(order.size())
				for i in order.size():
					d2[i] = s2[order[i]]
				na[key] = d2
		if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv:
			var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			var dc := PackedColorArray()
			dc.resize(order.size())
			for i in order.size():
				dc[i] = sc[order[i]]
			na[Mesh.ARRAY_COLOR] = dc
		na[Mesh.ARRAY_INDEX] = nidx
		var pc: Dictionary = pieces[c]
		var projected := bool(sd.get("room_finish", false)) or sd.has("joint_face")
		var fmt := int(sd.get("fmt", 0))
		if section:
			var cut_chart := job.has("wreck_skin") and sd.has("joint_face")
			var scale := float(job.get("cut_uv_scale", _section_texel_scale(float(job.get("L", 1.0))))) if cut_chart else _section_texel_scale(float(job.get("L", 1.0)))
			if _section_room_charts(na, scale, projected, abort, cut_chart):
				# Mixed trim charts can have very different ranges. Quantizing
				# them together can collapse the small triangles we just repaired.
				fmt &= ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
			if not is_same(abort, null) and abort.cancelled(): return
		var pc_surfs: Array = pc["surfs"]
		var surf_row: Dictionary = {"arrays": na, "mat": sd["mat"], "interior": sd.get("interior", false), "fmt": fmt, "tur": int(sd.get("tur", -1)), "skin": bool(sd.get("skin", false))}
		if bool(sd.get("room_finish", false)): surf_row["room_finish"] = true
		if bool(sd.get("kit_detail", false)): surf_row["kit_detail"] = true
		if bool(sd.get("fixture_lens", false)): surf_row["fixture_lens"] = true
		if sd.has("source_slot"):
			surf_row["source_slot"] = sd["source_slot"]
			surf_row["source_pose"] = xf
		if sd.has("joint_face"):
			surf_row["joint_face"] = sd["joint_face"]
			surf_row["joint"] = sd["joint"]
			surf_row["other_piece"] = sd["other_piece"]
		pc_surfs.append(surf_row)
		pc["n"] = int(pc["n"]) + order.size()
		var step := maxi(1, order.size() / 120)
		var points: PackedVector3Array = pc["pts"]
		for i in range(0, order.size(), step):
			points.append(pv[i])
		pc["pts"] = points
	if not is_same(progress, null):
		progress.note_surface_times(classify_start - start, pack_start - classify_start, Time.get_ticks_usec() - pack_start)
		if proxy_assigned_tris > 0:
			progress.note_proxy_surface()


# Issue 2966 polish: evaluate a point against the plan's bite shaft. Returns Vector2(e_wave, tdep) where e_wave < 1.0
# lies inside the shaft cross-section and tdep is signed height along bite.out (0 at skin, negative inward to -drill).
static func _open_bay_bite_eval(bite: Dictionary, q: Vector3) -> Vector2:
	if bite.is_empty():
		return Vector2(INF, -INF)
	var bc: Vector3 = bite["c"]
	var rx: float = maxf(float(bite["rx"]), 1e-4)
	var ry: float = maxf(float(bite["ry"]), 1e-4)
	var d: Vector3 = q - bc
	var bite_waves: Array = bite["waves"]
	if bite.has("drill"):
		var out_v: Vector3 = bite["out"]
		var tdep: float = d.dot(out_v)
		var dp: Vector3 = d - out_v * tdep
		var e: float = Vector2(dp.x / rx, Vector2(dp.y, dp.z).length() / ry).length_squared()
		if e < 1.55:
			e += _wave_sum(bite_waves, bc + dp)
		return Vector2(e, tdep)
	var e2: float = Vector2(d.x / rx, Vector2(d.y, d.z).length() / ry).length_squared()
	if e2 < 1.55:
		e2 += _wave_sum(bite_waves, q)
	return Vector2(e2, 0.0)


# Build tight X-sliced hull envelope bounds and sampled outer-hull points for one piece (worker-safe).
static func _open_bay_hull_slices(pc: Dictionary, abort: CutAbort) -> Dictionary:
	var hbox := AABB()
	var has_h := false
	var pts := PackedVector3Array()
	var surfs: Array = pc["surfs"]
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return {}
		var sd: Dictionary = surfs[si]
		if bool(sd.get("interior", false)) or sd.has("joint_face"):
			continue
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nv: int = vs.size()
		var stride: int = maxi(1, nv / 96)
		for i: int in nv:
			var p: Vector3 = vs[i]
			if not p.is_finite():
				continue
			if not has_h:
				hbox = AABB(p, Vector3.ZERO)
				has_h = true
			else:
				hbox = hbox.expand(p)
			if (i % stride) == 0:
				pts.append(p)
	if not has_h:
		return {}
	var nbins := 32
	var x0: float = hbox.position.x
	var span_x: float = maxf(hbox.size.x, 1e-4)
	var inv_dx: float = float(nbins) / span_x
	var ylo := PackedFloat32Array()
	var yhi := PackedFloat32Array()
	var zlo := PackedFloat32Array()
	var zhi := PackedFloat32Array()
	var cnt := PackedInt32Array()
	ylo.resize(nbins); ylo.fill(INF)
	yhi.resize(nbins); yhi.fill(-INF)
	zlo.resize(nbins); zlo.fill(INF)
	zhi.resize(nbins); zhi.fill(-INF)
	cnt.resize(nbins); cnt.fill(0)
	for si: int in surfs.size():
		var sd: Dictionary = surfs[si]
		if bool(sd.get("interior", false)) or sd.has("joint_face"):
			continue
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for i: int in vs.size():
			var p: Vector3 = vs[i]
			if not p.is_finite():
				continue
			var bi: int = clampi(int(floor((p.x - x0) * inv_dx)), 0, nbins - 1)
			if p.y < ylo[bi]: ylo[bi] = p.y
			if p.y > yhi[bi]: yhi[bi] = p.y
			if p.z < zlo[bi]: zlo[bi] = p.z
			if p.z > zhi[bi]: zhi[bi] = p.z
			cnt[bi] += 1
	var ylo_d := PackedFloat32Array()
	var yhi_d := PackedFloat32Array()
	var zlo_d := PackedFloat32Array()
	var zhi_d := PackedFloat32Array()
	var has_d := PackedByteArray()
	ylo_d.resize(nbins); yhi_d.resize(nbins)
	zlo_d.resize(nbins); zhi_d.resize(nbins)
	has_d.resize(nbins)
	for bi: int in nbins:
		var min_y: float = INF
		var max_y: float = -INF
		var min_z: float = INF
		var max_z: float = -INF
		var found := false
		for off: int in [-1, 0, 1]:
			var j: int = clampi(bi + off, 0, nbins - 1)
			if cnt[j] <= 0:
				continue
			if ylo[j] < min_y: min_y = ylo[j]
			if yhi[j] > max_y: max_y = yhi[j]
			if zlo[j] < min_z: min_z = zlo[j]
			if zhi[j] > max_z: max_z = zhi[j]
			found = true
		ylo_d[bi] = min_y
		yhi_d[bi] = max_y
		zlo_d[bi] = min_z
		zhi_d[bi] = max_z
		has_d[bi] = 1 if found else 0
	return {"box": hbox, "x0": x0, "inv_dx": inv_dx, "nbins": nbins,
		"ylo": ylo, "yhi": yhi, "zlo": zlo, "zhi": zhi, "cnt": cnt,
		"ylo_d": ylo_d, "yhi_d": yhi_d, "zlo_d": zlo_d, "zhi_d": zhi_d, "has_d": has_d,
		"pts": pts}


static func _open_bay_in_slice(slices: Dictionary, p: Vector3, margin: float) -> bool:
	var nbins: int = int(slices["nbins"])
	var bi: int = clampi(int(floor((p.x - float(slices["x0"])) * float(slices["inv_dx"]))), 0, nbins - 1)
	if slices.has("has_d"):
		var has_d: PackedByteArray = slices["has_d"]
		if has_d[bi] == 0:
			return true
		var ylo_d: PackedFloat32Array = slices["ylo_d"]
		var yhi_d: PackedFloat32Array = slices["yhi_d"]
		var zlo_d: PackedFloat32Array = slices["zlo_d"]
		var zhi_d: PackedFloat32Array = slices["zhi_d"]
		return p.y >= ylo_d[bi] - margin and p.y <= yhi_d[bi] + margin and p.z >= zlo_d[bi] - margin and p.z <= zhi_d[bi] + margin
	var cnt: PackedInt32Array = slices["cnt"]
	var ylo: PackedFloat32Array = slices["ylo"]
	var yhi: PackedFloat32Array = slices["yhi"]
	var zlo: PackedFloat32Array = slices["zlo"]
	var zhi: PackedFloat32Array = slices["zhi"]
	var min_y: float = INF
	var max_y: float = -INF
	var min_z: float = INF
	var max_z: float = -INF
	var found := false
	for off: int in [-1, 0, 1]:
		var j: int = clampi(bi + off, 0, nbins - 1)
		if cnt[j] <= 0:
			continue
		if ylo[j] < min_y: min_y = ylo[j]
		if yhi[j] > max_y: max_y = yhi[j]
		if zlo[j] < min_z: min_z = zlo[j]
		if zhi[j] > max_z: max_z = zhi[j]
		found = true
	if not found:
		return true
	return p.y >= min_y - margin and p.y <= max_y + margin and p.z >= min_z - margin and p.z <= max_z + margin


static func _open_bay_near_hull(pts: PackedVector3Array, p: Vector3, lim2: float) -> bool:
	for i: int in pts.size():
		if p.distance_squared_to(pts[i]) <= lim2:
			return true
	return false


static func _open_bay_append_skin(pc: Dictionary, out: PackedVector3Array, abort: CutAbort) -> void:
	var surfs: Array = pc["surfs"]
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[si]
		if not bool(sd.get("skin", false)):
			continue
		_section_faces(sd, out, abort)


static func _open_bay_point_enclosed(tm: TriangleMesh, p: Vector3, tol: float) -> bool:
	if is_same(tm, null):
		return true
	if not tm.intersect_ray(p, Vector3.UP).is_empty() and not tm.intersect_ray(p, Vector3.DOWN).is_empty():
		return true
	if not tm.intersect_ray(p, Vector3.FORWARD).is_empty() and not tm.intersect_ray(p, Vector3.BACK).is_empty():
		return true
	if tol > 0.0:
		for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
			var hit: Dictionary = tm.intersect_ray(p, d)
			if not hit.is_empty() and (hit["position"] as Vector3).distance_to(p) <= tol:
				return true
		for off: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
			var q: Vector3 = p + off * tol
			if not tm.intersect_ray(q, Vector3.UP).is_empty() and not tm.intersect_ray(q, Vector3.DOWN).is_empty():
				return true
			if not tm.intersect_ray(q, Vector3.FORWARD).is_empty() and not tm.intersect_ray(q, Vector3.BACK).is_empty():
				return true
	return false


static func _sunward_break_dist(br: Dictionary, p: Vector3) -> float:
	if br.has("waves"):
		if br.has("path"):
			if br.has("xmin") and br.has("xmax") and br.has("near") and br.has("cz") and br.has("hw") and br.has("cy"):
				return _break_f(br, p)
		elif br.has("at") and br.has("n") and br.has("k") and br.has("side") and br.has("zk"):
			return _break_f(br, p)
	var at_v: Variant = br.get("at", Vector3.ZERO)
	var n_v: Variant = br.get("n", Vector3.RIGHT)
	var at_p: Vector3 = (at_v as Vector3) if at_v is Vector3 else Vector3.ZERO
	var n_p: Vector3 = (n_v as Vector3) if n_v is Vector3 else Vector3.RIGHT
	if br.has("path") and br["path"] is PackedVector2Array and (br["path"] as PackedVector2Array).size() >= 2 and br.has("at") and br["at"] is Vector3:
		var sign_x: float = -1.0 if n_p.x < 0.0 else 1.0
		return (p.x - _break_x(br, p.z)) * sign_x
	var n_len: float = n_p.length()
	if n_len > 1e-6:
		return (p - at_p).dot(n_p / n_len)
	return p.x - at_p.x


static func _open_bay_near_any_break(plan: Dictionary, p: Vector3, band: float) -> bool:
	var breaks: Array = plan.get("breaks", [])
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent"):
			continue
		if absf(_sunward_break_dist(br, p)) < band:
			return true
	return false


# Deterministically bend and step exposed interior vertices strictly inward near transverse break planes, open peel
# bays / blast craters, and the bite crater lip so exposed decks, ribs, and bulkheads read as torn, buckled warship
# structure instead of square CAD boxes.
static func _open_bay_bend_vertex(plan: Dictionary, p: Vector3, hbox: AABB, slices: Dictionary, piece_tm: TriangleMesh, L: float, peel_zones: Array = [], faction: String = "") -> Vector3:
	var is_meridian: bool = faction == "meridian"
	var band: float = L * (0.056 if is_meridian else 0.068)
	var bend_scale: float = 0.45 if is_meridian else 1.0
	var breaks: Array = plan.get("breaks", [])
	var center: Vector3 = hbox.get_center()
	var best_dist: float = INF
	var best_idx: int = -1
	var best_f: float = 0.0
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		var f: float = _sunward_break_dist(br, p)
		var af: float = absf(f)
		if af < best_dist:
			best_dist = af
			best_idx = bi
			best_f = f
	var out_p: Vector3 = p
	# Ship-scaled smooth fracture profile across the transverse plane (avoid fast oscillation along the break normal
	# so the setback Jacobian stays strictly positive and never folds interior triangles).
	var k_t: float = 24.0 / maxf(L, 0.1)
	var jag1: float = 0.5 + 0.5 * sin(p.y * k_t * 1.15 + p.z * k_t * 0.85)
	var jag2: float = 0.5 + 0.5 * cos(p.z * k_t * 1.25 - p.y * k_t * 0.75)
	var check_tol: float = L * 0.008
	if best_idx >= 0 and best_dist < band:
		var br: Dictionary = breaks[best_idx]
		var t: float = clampf(1.0 - best_dist / band, 0.0, 1.0)
		var w: float = t * t
		var n_raw_br: Variant = br.get("n", Vector3.RIGHT)
		var n_br: Vector3 = (n_raw_br as Vector3).normalized() if (n_raw_br is Vector3 and (n_raw_br as Vector3).length_squared() > 1e-8) else Vector3.RIGHT
		var inward_n: Vector3 = n_br if best_f >= 0.0 else -n_br
		# Issue 4103: Meridian breaks snap more crisply along modular ribs with less organic melt-sag than Sunward.
		var setback: float = L * 0.017 * (0.72 if is_meridian else 1.0) * w * (0.40 + 0.60 * jag1)
		var to_cy: float = center.y - p.y
		var inward_y: float = (1.0 if to_cy >= 0.0 else -1.0) * minf(absf(to_cy) * 0.25, L * 0.011 * bend_scale * w * (0.30 + 0.70 * jag2))
		var to_cz: float = center.z - p.z
		var inward_z: float = (1.0 if to_cz >= 0.0 else -1.0) * minf(absf(to_cz) * 0.25, L * 0.009 * bend_scale * w * (0.35 + 0.65 * jag1))
		var disp: Vector3 = inward_n * setback + Vector3(0.0, inward_y, inward_z)
		for frac: float in [1.0, 0.5, 0.25]:
			var cand: Vector3 = out_p + disp * frac
			if hbox.has_point(cand) and _open_bay_in_slice(slices, cand, 0.0) and _open_bay_point_enclosed(piece_tm, cand, check_tol):
				var new_f: float = _sunward_break_dist(br, cand)
				if (best_f >= 0.0 and new_f > 0.0) or (best_f < 0.0 and new_f < 0.0):
					out_p = cand
					break
	for pz_i: int in peel_zones.size():
		var peel: Dictionary = peel_zones[pz_i]
		var x0: float = float(peel["x0"])
		var x1: float = float(peel["x1"])
		if out_p.x < x0 - L * 0.025 or out_p.x > x1 + L * 0.025:
			continue
		var at_p: Vector3 = peel["at"]
		var n_in: Vector3 = peel["n_in"]
		var bay_d: float = maxf(float(peel["bay_depth"]), L * 0.03)
		var into: float = (out_p - at_p).dot(n_in)
		if into < -L * 0.015 or into > bay_d * 0.72:
			continue
		var top_w: float = clampf(1.0 - maxf(into, 0.0) / (bay_d * 0.72), 0.0, 1.0)
		var sx: float = maxf(x1 - x0, 1e-4)
		var u_p: float = clampf((out_p.x - x0) / sx, 0.0, 1.0)
		var hb: float = maxf(float(peel["half_beam"]), L * 0.05)
		var zn: float = clampf(out_p.z / hb, -1.0, 1.0)
		var pocket_d: float = _sunward_peel_blast_sdf(out_p, peel, false)
		var rim_w: float = clampf(1.0 - maxf(pocket_d, 0.0) / maxf(L * 0.075, 1e-4), 0.0, 1.0)
		var bw_p: float = top_w * (0.35 + 0.65 * rim_w * rim_w)
		if bw_p <= 0.02:
			continue
		# Asymmetric blast sag into the bay plus staggered rib/girder buckle along X and inward Z so snapped stubs
		# and blown-out deck edges tilt unevenly instead of forming a pristine parallel grid.
		var sag_wave: float = 0.45 + 0.55 * sin(u_p * 11.4 + zn * 3.7 + 0.4)
		var tilt_x: float = sin(u_p * 13.7 + zn * 3.1 - 0.6) * L * 0.020 * bw_p
		var to_cz_p: float = center.z - out_p.z
		var bend_z_raw: float = cos(u_p * 9.4 - zn * 4.3 + 0.9) * L * 0.014 * bw_p
		var bend_z: float = clampf(bend_z_raw, -absf(to_cz_p) * 0.35, absf(to_cz_p) * 0.35)
		if to_cz_p != 0.0 and bend_z * to_cz_p < 0.0:
			bend_z *= 0.35
		var disp_p: Vector3 = n_in * (L * 0.024 * bw_p * sag_wave) + Vector3(tilt_x, 0.0, bend_z)
		for frac_p: float in [1.0, 0.5, 0.25]:
			var cand_p: Vector3 = out_p + disp_p * frac_p
			if hbox.has_point(cand_p) and _open_bay_in_slice(slices, cand_p, 0.0) and _open_bay_point_enclosed(piece_tm, cand_p, check_tol):
				out_p = cand_p
				break
	var bite: Dictionary = plan.get("bite", {})
	if not bite.is_empty() and bite.has("drill"):
		var drill: float = maxf(float(bite["drill"]), 1e-4)
		var ev: Vector2 = _open_bay_bite_eval(bite, out_p)
		if ev.x < 1.08 and ev.y > -drill * 0.48 and ev.y < drill * 0.15:
			var radial_w: float = clampf(1.0 - maxf(ev.x - 0.55, 0.0) / 0.53, 0.0, 1.0)
			var depth_w: float = clampf((ev.y + drill * 0.48) / (drill * 0.30), 0.0, 1.0)
			var bw: float = radial_w * radial_w * depth_w * depth_w
			var out_v: Vector3 = bite["out"]
			var to_cy2: float = center.y - out_p.y
			var bend_y: float = (1.0 if to_cy2 >= 0.0 else -1.0) * minf(absf(to_cy2) * 0.25, L * 0.007 * bw * (0.30 + 0.70 * jag1))
			var disp_b: Vector3 = -out_v * (L * 0.014 * bw * (0.40 + 0.60 * jag1)) + Vector3(0.0, bend_y, 0.0)
			for frac_b: float in [1.0, 0.5, 0.25]:
				var cand_b: Vector3 = out_p + disp_b * frac_b
				if hbox.has_point(cand_b) and _open_bay_point_enclosed(piece_tm, cand_b, check_tol):
					var ok_breaks := true
					for bi2: int in breaks.size():
						var br2: Dictionary = breaks[bi2]
						if br2.has("parent") or br2.has("span"):
							continue
						var f0: float = _sunward_break_dist(br2, out_p)
						var f1: float = _sunward_break_dist(br2, cand_b)
						if (f0 >= 0.0 and f1 <= 0.0) or (f0 < 0.0 and f1 >= 0.0):
							ok_breaks = false
							break
					if ok_breaks:
						out_p = cand_b
						break
	return out_p


static func _open_bay_solve_bends(surf_verts: Array, tris_per_surf: Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, abort: CutAbort, peel_zones: Array = [], faction: String = "") -> Dictionary:
	var q_bend: float = maxf(L * 0.000001, 1e-6)
	var bweld := {}
	var bend_orig := PackedVector3Array()
	var bend_pos := PackedVector3Array()
	var surf_bwid: Array = []
	var surf_moved := PackedByteArray()
	surf_moved.resize(surf_verts.size())
	surf_moved.fill(0)
	var any_moved := false
	var breaks: Array = plan.get("breaks", [])
	var bite: Dictionary = plan.get("bite", {})
	var has_bite: bool = not bite.is_empty() and bite.has("drill")
	var bite_c: Vector3 = (bite["c"] as Vector3) if has_bite else Vector3.ZERO
	var bite_r2: float = 0.0
	if has_bite:
		var bite_r: float = maxf(float(bite["rx"]), float(bite["ry"])) * 1.45 + float(bite["drill"]) * 0.70
		bite_r2 = bite_r * bite_r
	var band: float = L * 0.072
	var t_breaks: Array = []
	var t_xlo := PackedFloat32Array()
	var t_xhi := PackedFloat32Array()
	var wave_pad: float = band + L * 0.16
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		t_breaks.append(br)
		var at_v: Variant = br.get("at", Vector3.ZERO)
		var bx0: float = (at_v as Vector3).x if at_v is Vector3 else 0.0
		var bx1: float = bx0
		if br.has("path") and br["path"] is PackedVector2Array:
			for pt_b: Vector2 in br["path"]:
				if pt_b.x < bx0: bx0 = pt_b.x
				if pt_b.x > bx1: bx1 = pt_b.x
		t_xlo.append(bx0 - wave_pad)
		t_xhi.append(bx1 + wave_pad)
	for k: int in surf_verts.size():
		if not is_same(abort, null) and abort.cancelled():
			return {}
		var vs: PackedVector3Array = surf_verts[k]
		var tris: PackedInt32Array = tris_per_surf[k]
		var bwid := PackedInt32Array()
		bwid.resize(vs.size())
		bwid.fill(-1)
		var seen := PackedByteArray()
		seen.resize(vs.size())
		seen.fill(0)
		for i: int in tris.size():
			var vi: int = tris[i]
			if vi < 0 or vi >= vs.size():
				continue
			if seen[vi] != 0:
				continue
			seen[vi] = 1
			var p: Vector3 = vs[vi]
			if not p.is_finite():
				continue
			# Fast spatial reject: skip vertices far outside every break plane, peel bay, and bite crater.
			var maybe_active: bool = has_bite and p.distance_squared_to(bite_c) <= bite_r2
			if not maybe_active:
				for bi: int in t_breaks.size():
					if p.x < t_xlo[bi] or p.x > t_xhi[bi]:
						continue
					if absf(_sunward_break_dist(t_breaks[bi], p)) < band:
						maybe_active = true
						break
			if not maybe_active:
				for pz_i: int in peel_zones.size():
					var peel: Dictionary = peel_zones[pz_i]
					if p.x >= float(peel["x0"]) - L * 0.03 and p.x <= float(peel["x1"]) + L * 0.03:
						var into: float = (p - (peel["at"] as Vector3)).dot(peel["n_in"] as Vector3)
						if into >= -L * 0.02 and into <= maxf(float(peel["bay_depth"]), L * 0.03) * 0.74:
							maybe_active = true
							break
			if not maybe_active:
				continue
			var wk := Vector3i(roundi(p.x / q_bend), roundi(p.y / q_bend), roundi(p.z / q_bend))
			var w: int = int(bweld.get(wk, -1))
			if w < 0:
				var q: Vector3 = _open_bay_bend_vertex(plan, p, hbox, slices, envelope, L, peel_zones, faction)
				if q != p:
					w = bend_orig.size()
					bweld[wk] = w
					bend_orig.append(p)
					bend_pos.append(q)
					any_moved = true
				else:
					bweld[wk] = -2
					continue
			elif w == -2:
				continue
			bwid[vi] = w
			surf_moved[k] = 1
		surf_bwid.append(bwid)
	# Guard bent interior triangles against flips, collapses, or steep folds (>30 deg) on one shared
	# welded vertex table across all surviving interior surfaces so adjacent materials stay closed at seams.
	if any_moved:
		var act_wa := PackedInt32Array()
		var act_wb := PackedInt32Array()
		var act_wc := PackedInt32Array()
		var act_oa := PackedVector3Array()
		var act_ob := PackedVector3Array()
		var act_oc := PackedVector3Array()
		var act_n0 := PackedVector3Array()
		var act_a0sq := PackedFloat32Array()
		for k: int in surf_verts.size():
			if surf_moved[k] == 0:
				continue
			var vs: PackedVector3Array = surf_verts[k]
			var tris: PackedInt32Array = tris_per_surf[k]
			var bwid: PackedInt32Array = surf_bwid[k]
			for t: int in range(0, tris.size() - 2, 3):
				var ia: int = tris[t]
				var ib: int = tris[t + 1]
				var ic: int = tris[t + 2]
				if not _sunward_valid_tri(vs, ia, ib, ic):
					continue
				var wa: int = bwid[ia]
				var wb: int = bwid[ib]
				var wc: int = bwid[ic]
				if wa < 0 and wb < 0 and wc < 0:
					continue
				var oa: Vector3 = vs[ia]
				var ob: Vector3 = vs[ib]
				var oc: Vector3 = vs[ic]
				var n0: Vector3 = (ob - oa).cross(oc - oa)
				var a0_sq: float = n0.length_squared()
				if not is_finite(a0_sq) or a0_sq <= 1e-22:
					continue
				act_wa.append(wa); act_wb.append(wb); act_wc.append(wc)
				act_oa.append(oa); act_ob.append(ob); act_oc.append(oc)
				act_n0.append(n0); act_a0sq.append(a0_sq)
		var converged := false
		for pass_i: int in 32:
			if not is_same(abort, null) and abort.cancelled():
				return {}
			var relax := {}
			for ai: int in act_wa.size():
				var wa: int = act_wa[ai]
				var wb: int = act_wb[ai]
				var wc: int = act_wc[ai]
				var da: Vector3 = (bend_pos[wa] - bend_orig[wa]) if wa >= 0 else Vector3.ZERO
				var db: Vector3 = (bend_pos[wb] - bend_orig[wb]) if wb >= 0 else Vector3.ZERO
				var dc: Vector3 = (bend_pos[wc] - bend_orig[wc]) if wc >= 0 else Vector3.ZERO
				if da == Vector3.ZERO and db == Vector3.ZERO and dc == Vector3.ZERO:
					continue
				var oa: Vector3 = act_oa[ai]
				var ob: Vector3 = act_ob[ai]
				var oc: Vector3 = act_oc[ai]
				var pa: Vector3 = (bend_pos[wa] if oa == bend_orig[wa] else oa + da) if wa >= 0 and da != Vector3.ZERO else oa
				var pb: Vector3 = (bend_pos[wb] if ob == bend_orig[wb] else ob + db) if wb >= 0 and db != Vector3.ZERO else ob
				var pc_v: Vector3 = (bend_pos[wc] if oc == bend_orig[wc] else oc + dc) if wc >= 0 and dc != Vector3.ZERO else oc
				var n1: Vector3 = (pb - pa).cross(pc_v - pa)
				var a1_sq: float = n1.length_squared()
				var a0_sq: float = act_a0sq[ai]
				if a1_sq < a0_sq * 0.09 or act_n0[ai].dot(n1) < sqrt(a0_sq * a1_sq) * 0.86:
					if wa >= 0: relax[wa] = true
					if wb >= 0: relax[wb] = true
					if wc >= 0: relax[wc] = true
			if relax.is_empty():
				converged = true
				break
			for w: int in relax:
				bend_pos[w] = bend_orig[w] if pass_i >= 4 else bend_orig[w].lerp(bend_pos[w], 0.5)
		if not converged:
			bend_pos = bend_orig.duplicate()
			surf_moved.fill(0)
	return {"bwid": surf_bwid, "orig": bend_orig, "pos": bend_pos, "surf_moved": surf_moved}


static func _open_bay_compact_surface(arr: Array, keep_tris: PackedInt32Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, do_bend: bool, shift_uv: bool = true, bwid: PackedInt32Array = PackedInt32Array(), bend_orig: PackedVector3Array = PackedVector3Array(), bend_pos: PackedVector3Array = PackedVector3Array()) -> Array:
	var old_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nv: int = old_v.size()
	var remap := PackedInt32Array()
	remap.resize(nv)
	remap.fill(-1)
	var order := PackedInt32Array()
	var nidx := PackedInt32Array()
	for t: int in range(0, keep_tris.size() - 2, 3):
		var oa: int = keep_tris[t]
		var ob: int = keep_tris[t + 1]
		var oc: int = keep_tris[t + 2]
		if not _sunward_valid_tri(old_v, oa, ob, oc):
			continue
		for o: int in [oa, ob, oc]:
			var m: int = remap[o]
			if m < 0:
				m = order.size()
				remap[o] = m
				order.append(o)
			nidx.append(m)
	var n_ord: int = order.size()
	var orig_v := PackedVector3Array()
	var pv := PackedVector3Array()
	orig_v.resize(n_ord)
	pv.resize(n_ord)
	var use_bwid: PackedInt32Array = bwid
	var use_orig: PackedVector3Array = bend_orig
	var use_pos: PackedVector3Array = bend_pos
	if do_bend and use_bwid.size() != nv:
		var solved: Dictionary = _open_bay_solve_bends([old_v], [keep_tris], plan, hbox, slices, envelope, L, null)
		var bwid_arr: Array = solved.get("bwid", [])
		if not bwid_arr.is_empty():
			use_bwid = bwid_arr[0]
			use_orig = solved["orig"]
			use_pos = solved["pos"]
	var any_moved := false
	var has_solved: bool = do_bend and use_bwid.size() == nv and not use_orig.is_empty()
	for i: int in n_ord:
		var o: int = order[i]
		var p: Vector3 = old_v[o]
		orig_v[i] = p
		var q: Vector3 = p
		if has_solved:
			var w: int = use_bwid[o]
			if w >= 0:
				var bo: Vector3 = use_orig[w]
				var bp: Vector3 = use_pos[w]
				var disp: Vector3 = bp - bo
				if disp != Vector3.ZERO:
					q = bp if p == bo else p + disp
		pv[i] = q
		if q != p:
			any_moved = true
	var na: Array = []
	na.resize(Mesh.ARRAY_MAX)
	var dn := PackedVector3Array()
	var has_n: bool = arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv
	if has_n:
		var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		dn.resize(n_ord)
		for i: int in n_ord:
			dn[i] = sn[order[i]]
	var dt := PackedFloat32Array()
	var has_t: bool = arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4
	if has_t:
		var st: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		dt.resize(n_ord * 4)
		for i: int in n_ord:
			var o4: int = order[i] * 4
			dt[i * 4] = st[o4]
			dt[i * 4 + 1] = st[o4 + 1]
			dt[i * 4 + 2] = st[o4 + 2]
			dt[i * 4 + 3] = st[o4 + 3]
	var duv := PackedVector2Array()
	var has_uv: bool = arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == nv
	if has_uv:
		var s2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		duv.resize(n_ord)
		for i: int in n_ord:
			duv[i] = s2[order[i]]
	var duv2 := PackedVector2Array()
	var has_uv2: bool = arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == nv
	if has_uv2:
		var s2b: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
		duv2.resize(n_ord)
		for i: int in n_ord:
			duv2[i] = s2b[order[i]]
	var dc := PackedColorArray()
	var has_c: bool = arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv
	if has_c:
		var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		dc.resize(n_ord)
		for i: int in n_ord:
			dc[i] = sc[order[i]]
	# Keep repeating trim UVs unstretched across stepped/bent break-plane edges by advancing UV along each
	# triangle's original in-plane UV gradient. Split a bent vertex only where adjacent triangles disagree.
	if any_moved and shift_uv and has_uv:
		var orig_uv: PackedVector2Array = duv.duplicate()
		var uv_set := PackedByteArray()
		uv_set.resize(n_ord)
		uv_set.fill(0)
		for t: int in range(0, nidx.size() - 2, 3):
			var ia: int = nidx[t]
			var ib: int = nidx[t + 1]
			var ic: int = nidx[t + 2]
			if pv[ia] == orig_v[ia] and pv[ib] == orig_v[ib] and pv[ic] == orig_v[ic]:
				continue
			var ab: Vector3 = orig_v[ib] - orig_v[ia]
			var ac: Vector3 = orig_v[ic] - orig_v[ia]
			var n0: Vector3 = ab.cross(ac)
			var area2: float = n0.length_squared()
			if area2 <= 1e-22:
				continue
			var dub: Vector2 = orig_uv[ib] - orig_uv[ia]
			var duc: Vector2 = orig_uv[ic] - orig_uv[ia]
			var eb: Vector3 = ac.cross(n0) / area2
			var ec: Vector3 = n0.cross(ab) / area2
			var gu: Vector3 = eb * dub.x + ec * duc.x
			var gv: Vector3 = eb * dub.y + ec * duc.y
			if not (gu.is_finite() and gv.is_finite()):
				continue
			for k: int in 3:
				var vi: int = nidx[t + k]
				var delta: Vector3 = pv[vi] - orig_v[vi]
				if delta.length_squared() <= 1e-14:
					continue
				var target_uv: Vector2 = orig_uv[vi] + Vector2(delta.dot(gu), delta.dot(gv))
				if uv_set[vi] == 0:
					duv[vi] = target_uv
					uv_set[vi] = 1
				elif duv[vi].distance_squared_to(target_uv) > 1e-10:
					var ni: int = pv.size()
					pv.append(pv[vi])
					if has_n:
						dn.append(dn[vi])
					if has_t:
						var t4: int = vi * 4
						dt.append_array(PackedFloat32Array([dt[t4], dt[t4 + 1], dt[t4 + 2], dt[t4 + 3]]))
					duv.append(target_uv)
					if has_uv2:
						duv2.append(duv2[vi])
					if has_c:
						dc.append(dc[vi])
					nidx[t + k] = ni
	na[Mesh.ARRAY_VERTEX] = pv
	if has_n:
		na[Mesh.ARRAY_NORMAL] = dn
	if has_t:
		na[Mesh.ARRAY_TANGENT] = dt
	if has_uv:
		na[Mesh.ARRAY_TEX_UV] = duv
	if has_uv2:
		na[Mesh.ARRAY_TEX_UV2] = duv2
	if has_c:
		na[Mesh.ARRAY_COLOR] = dc
	na[Mesh.ARRAY_INDEX] = nidx
	return na


# Issue 2966 polish (Sunward open bays, worker-safe):
# 1. Clip interior triangles protruding outside the piece's own curved hull envelope and punch through the outer bite lip.
# 2. Cull tiny paper-thin disconnected interior slivers and orphaned floating islands via welded connected components.
# 3. Fracture, step, and bend surviving break-plane and bite-rim interior vertices strictly inward.
static func _polish_open_bay_piece(pc: Dictionary, plan: Dictionary, piece_tm: TriangleMesh, abort: CutAbort) -> void:
	var slices: Dictionary = _open_bay_hull_slices(pc, abort)
	if slices.is_empty():
		return
	var L: float = maxf(float(pc.get("L", plan.get("L", 1.0))), 0.1)
	var pc_faction: String = str(pc.get("faction", ""))
	var hbox: AABB = slices["box"]
	var hbox_grow: AABB = hbox.grow(L * 0.004)
	var hull_pts: PackedVector3Array = slices["pts"]
	var bite: Dictionary = plan.get("bite", {})
	var has_drill: bool = not bite.is_empty() and bite.has("drill")
	var drill: float = float(bite.get("drill", 0.0)) if has_drill else 0.0
	var bite_c: Vector3 = (bite["c"] as Vector3) if has_drill else Vector3.ZERO
	var bite_r2: float = 0.0
	if has_drill:
		var bite_r: float = maxf(float(bite["rx"]), float(bite["ry"])) * 1.45 + drill * 0.70
		bite_r2 = bite_r * bite_r
	var slice_margin: float = L * 0.018
	var edge_band: float = L * 0.05
	var piece_tol: float = L * 0.010
	var nbins_s: int = int(slices["nbins"])
	var x0_s: float = float(slices["x0"])
	var inv_dx_s: float = float(slices["inv_dx"])
	var ylo_d: PackedFloat32Array = slices["ylo_d"]
	var yhi_d: PackedFloat32Array = slices["yhi_d"]
	var zlo_d: PackedFloat32Array = slices["zlo_d"]
	var zhi_d: PackedFloat32Array = slices["zhi_d"]
	var has_d: PackedByteArray = slices["has_d"]
	var active_breaks: Array = []
	var br_xlo := PackedFloat32Array()
	var br_xhi := PackedFloat32Array()
	var br_pad: float = edge_band + L * 0.16
	for br_a: Dictionary in plan.get("breaks", []):
		if br_a.has("parent"):
			continue
		active_breaks.append(br_a)
		var at_a: Variant = br_a.get("at", Vector3.ZERO)
		var ax0: float = (at_a as Vector3).x if at_a is Vector3 else 0.0
		var ax1: float = ax0
		if br_a.has("path") and br_a["path"] is PackedVector2Array:
			for pt_a: Vector2 in br_a["path"]:
				if pt_a.x < ax0: ax0 = pt_a.x
				if pt_a.x > ax1: ax1 = pt_a.x
		br_xlo.append(ax0 - br_pad)
		br_xhi.append(ax1 + br_pad)
	var has_piece_tm: bool = not is_same(piece_tm, null) and not active_breaks.is_empty()
	var q_encl: float = maxf(L * 0.0002, 1e-5)
	var encl_cache := {}
	var surfs: Array = pc["surfs"]
	var in_surfs := PackedInt32Array()
	var kept_per_surf: Array = []
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[si]
		if not bool(sd.get("interior", false)) or sd.has("joint_face"):
			continue
		if not bool(sd.get("fixture_lens", false)):
			var sd_arr_in: Array = sd["arrays"]
			sd["arrays"] = _sunward_carve_interior_surface(sd_arr_in, plan, [], hbox, L, true, abort, pc_faction)
			if not is_same(abort, null) and abort.cancelled():
				return
		var is_liner: bool = bool(sd.get("room_finish", false))
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var nv_s: int = vs.size()
		# Pre-compute per-vertex box and dilated-slice membership once instead of 3x per triangle.
		var v_box := PackedByteArray()
		v_box.resize(nv_s)
		var v_slice := PackedByteArray()
		v_slice.resize(nv_s)
		for vi: int in nv_s:
			var pv: Vector3 = vs[vi]
			if not pv.is_finite() or not hbox_grow.has_point(pv):
				v_box[vi] = 0
				v_slice[vi] = 0
				continue
			v_box[vi] = 1
			var bi_s: int = clampi(int(floor((pv.x - x0_s) * inv_dx_s)), 0, nbins_s - 1)
			if has_d[bi_s] == 0 or (pv.y >= ylo_d[bi_s] - slice_margin and pv.y <= yhi_d[bi_s] + slice_margin and pv.z >= zlo_d[bi_s] - slice_margin and pv.z <= zhi_d[bi_s] + slice_margin):
				v_slice[vi] = 1
			else:
				v_slice[vi] = 0
		var v_encl := PackedByteArray()
		if has_piece_tm:
			v_encl.resize(nv_s)
			v_encl.fill(0)
		var kept := PackedInt32Array()
		for t: int in range(0, idx.size() - 2, 3):
			var ia: int = idx[t]
			var ib: int = idx[t + 1]
			var ic: int = idx[t + 2]
			if ia < 0 or ib < 0 or ic < 0 or ia >= nv_s or ib >= nv_s or ic >= nv_s:
				continue
			if v_box[ia] == 0 or v_box[ib] == 0 or v_box[ic] == 0:
				continue
			var a: Vector3 = vs[ia]
			var b: Vector3 = vs[ib]
			var c: Vector3 = vs[ic]
			var q: Vector3 = (a + b + c) / 3.0
			var in_bite := false
			if has_drill and q.distance_squared_to(bite_c) <= bite_r2:
				var ev: Vector2 = _open_bay_bite_eval(bite, q)
				if is_liner:
					if ev.x < 1.08 and ev.y > -drill * 0.48:
						continue
				else:
					if ev.x < 0.72 and ev.y > -drill * 0.14:
						continue
					in_bite = ev.x < 1.15
			if not in_bite:
				if v_slice[ia] == 0 or v_slice[ib] == 0 or v_slice[ic] == 0:
					continue
			if has_piece_tm:
				var near_br := false
				for abi: int in active_breaks.size():
					if q.x < br_xlo[abi] or q.x > br_xhi[abi]:
						continue
					if absf(_sunward_break_dist(active_breaks[abi], q)) < edge_band:
						near_br = true
						break
				if near_br:
					var encl_ok := true
					for vi_e: int in [ia, ib, ic]:
						var st_e: int = v_encl[vi_e]
						if st_e == 0:
							var pe: Vector3 = vs[vi_e]
							var ek := Vector3i(roundi(pe.x / q_encl), roundi(pe.y / q_encl), roundi(pe.z / q_encl))
							var cached: int = int(encl_cache.get(ek, 0))
							if cached == 0:
								cached = 2 if _open_bay_point_enclosed(piece_tm, pe, piece_tol) else 1
								encl_cache[ek] = cached
							st_e = cached
							v_encl[vi_e] = st_e
						if st_e == 1:
							encl_ok = false
							break
					if not encl_ok:
						continue
			kept.append(ia)
			kept.append(ib)
			kept.append(ic)
		in_surfs.append(si)
		kept_per_surf.append(kept)
	if in_surfs.is_empty():
		return
	# Welded union-find across all interior surfaces of this piece to cull disconnected floating slivers and orphan shards.
	var q_weld: float = maxf(L * 0.002, 1e-5)
	var weld := {}
	var wpos := PackedVector3Array()
	var surf_wid: Array = []
	for k: int in in_surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[in_surfs[k]]
		var arr_k: Array = sd["arrays"]
		var vs: PackedVector3Array = arr_k[Mesh.ARRAY_VERTEX]
		var kept: PackedInt32Array = kept_per_surf[k]
		var wid := PackedInt32Array()
		wid.resize(vs.size())
		wid.fill(-1)
		for i: int in kept.size():
			var vi: int = kept[i]
			if wid[vi] >= 0:
				continue
			var p: Vector3 = vs[vi]
			var wk := Vector3i(roundi(p.x / q_weld), roundi(p.y / q_weld), roundi(p.z / q_weld))
			var w: int = int(weld.get(wk, -1))
			if w < 0:
				w = wpos.size()
				weld[wk] = w
				wpos.append(p)
			wid[vi] = w
		surf_wid.append(wid)
	var nw: int = wpos.size()
	var root := PackedInt32Array()
	var drop_comp := {}
	if nw > 0:
		root.resize(nw)
		for i: int in nw:
			root[i] = i
		for k: int in in_surfs.size():
			var kept: PackedInt32Array = kept_per_surf[k]
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, kept.size() - 2, 3):
				var ra: int = _uf_find(root, wid[kept[t]])
				var rb: int = _uf_find(root, wid[kept[t + 1]])
				if ra != rb:
					root[rb] = ra
				var rc: int = _uf_find(root, wid[kept[t + 2]])
				if ra != rc:
					root[rc] = ra
		var comp_lo := {}
		var comp_hi := {}
		var comp_area := {}
		var comp_tris := {}
		var comp_lens := {}
		var w_root := PackedInt32Array()
		w_root.resize(nw)
		for w: int in nw:
			var r: int = _uf_find(root, w)
			w_root[w] = r
			var p: Vector3 = wpos[w]
			if comp_lo.has(r):
				comp_lo[r] = (comp_lo[r] as Vector3).min(p)
				comp_hi[r] = (comp_hi[r] as Vector3).max(p)
			else:
				comp_lo[r] = p
				comp_hi[r] = p
		for k: int in in_surfs.size():
			var sd: Dictionary = surfs[in_surfs[k]]
			var is_lens: bool = bool(sd.get("fixture_lens", false))
			var arr_c: Array = sd["arrays"]
			var vs: PackedVector3Array = arr_c[Mesh.ARRAY_VERTEX]
			var kept: PackedInt32Array = kept_per_surf[k]
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, kept.size() - 2, 3):
				var r: int = w_root[wid[kept[t]]]
				var area: float = (vs[kept[t + 1]] - vs[kept[t]]).cross(vs[kept[t + 2]] - vs[kept[t]]).length() * 0.5
				comp_area[r] = float(comp_area.get(r, 0.0)) + area
				comp_tris[r] = int(comp_tris.get(r, 0)) + 1
				if is_lens:
					comp_lens[r] = true
		var tiny_area: float = L * L * 0.00008
		var strip_area: float = L * L * 0.00035
		var orphan_area: float = L * L * 0.006
		var orphan_cands := {}
		for r: int in comp_lo:
			var ext: Vector3 = (comp_hi[r] as Vector3) - (comp_lo[r] as Vector3)
			var max_e: float = maxf(ext.x, maxf(ext.y, ext.z))
			var min_e: float = minf(ext.x, minf(ext.y, ext.z))
			var ca: float = float(comp_area.get(r, 0.0))
			var ct: int = int(comp_tris.get(r, 0))
			var has_lens: bool = bool(comp_lens.get(r, false))
			var is_tiny: bool = (not has_lens) and ca < tiny_area and max_e < L * 0.030 and ct <= 6
			var is_strip: bool = (not has_lens) and min_e < L * 0.0045 and ct <= 10 and ca < strip_area
			if is_tiny or is_strip:
				drop_comp[r] = true
			elif ca < orphan_area:
				orphan_cands[r] = false
		if not orphan_cands.is_empty():
			var near_lim2: float = (L * 0.14) * (L * 0.14)
			for w: int in nw:
				var r: int = w_root[w]
				if orphan_cands.has(r) and not bool(orphan_cands[r]):
					if _open_bay_near_hull(hull_pts, wpos[w], near_lim2):
						orphan_cands[r] = true
			for r: int in orphan_cands:
				if not bool(orphan_cands[r]):
					drop_comp[r] = true
	var remove_surfs := {}
	var final_per_surf: Array = []
	var live_k := PackedInt32Array()
	var live_verts: Array = []
	var live_tris: Array = []
	var total_n: int = 0
	for k: int in in_surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var si: int = in_surfs[k]
		var sd: Dictionary = surfs[si]
		var kept: PackedInt32Array = kept_per_surf[k]
		var final_tris := PackedInt32Array()
		if not kept.is_empty():
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, kept.size() - 2, 3):
				var r: int = _uf_find(root, wid[kept[t]])
				if drop_comp.has(r):
					continue
				final_tris.append(kept[t])
				final_tris.append(kept[t + 1])
				final_tris.append(kept[t + 2])
		final_per_surf.append(final_tris)
		if final_tris.is_empty():
			remove_surfs[si] = true
		else:
			var arr_f: Array = sd["arrays"]
			live_k.append(k)
			live_verts.append(arr_f[Mesh.ARRAY_VERTEX])
			live_tris.append(final_tris)
	if not live_k.is_empty():
		var solved: Dictionary = _open_bay_solve_bends(live_verts, live_tris, plan, hbox, slices, piece_tm, L, abort, [], pc_faction)
		if not is_same(abort, null) and abort.cancelled():
			return
		var bend_bwids: Array = solved.get("bwid", [])
		var bend_orig: PackedVector3Array = solved.get("orig", PackedVector3Array())
		var bend_pos: PackedVector3Array = solved.get("pos", PackedVector3Array())
		for li: int in live_k.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var k: int = live_k[li]
			var si: int = in_surfs[k]
			var sd: Dictionary = surfs[si]
			var final_tris: PackedInt32Array = final_per_surf[k]
			var bwid_li: PackedInt32Array = bend_bwids[li] if li < bend_bwids.size() else PackedInt32Array()
			var shift_uv: bool = not bool(sd.get("fixture_lens", false))
			var sd_arr_c: Array = sd["arrays"]
			sd["arrays"] = _open_bay_compact_surface(sd_arr_c, final_tris, plan, hbox, slices, piece_tm, L, true, shift_uv, bwid_li, bend_orig, bend_pos)
	if not remove_surfs.is_empty():
		var next_surfs: Array = []
		for si: int in surfs.size():
			if not remove_surfs.has(si):
				next_surfs.append(surfs[si])
		pc["surfs"] = next_surfs
	var final_surfs: Array = pc["surfs"]
	var next_pts := PackedVector3Array()
	for si_n: int in final_surfs.size():
		var sd_n: Dictionary = final_surfs[si_n]
		var arr_n: Array = sd_n["arrays"]
		var vs_n: PackedVector3Array = arr_n[Mesh.ARRAY_VERTEX]
		var nv_n: int = vs_n.size()
		total_n += nv_n
		var step_n: int = maxi(1, nv_n / 120)
		for vi_n: int in range(0, nv_n, step_n):
			next_pts.append(vs_n[vi_n])
	pc["n"] = total_n
	pc["pts"] = next_pts


# Issue 2966 r2: shared Sunward jagged open-bay peel overhangs & violently blasted internal structure
# (runs cleanly on worker threads for both _split_labels ships like Bastion V17_37 / #3156 and _cut ships like Vigil V16_37).
static func _sunward_valid_tri(vl: PackedVector3Array, a: int, b: int, c: int) -> bool:
	var nv: int = vl.size()
	if a < 0 or b < 0 or c < 0 or a >= nv or b >= nv or c >= nv:
		return false
	return vl[a].is_finite() and vl[b].is_finite() and vl[c].is_finite()


static func _sunward_peel_reach(u: float, side: float) -> float:
	if side >= 0.0:
		return clampf(0.32 + 0.24 * sin(u * 9.8 + 0.6) + 0.15 * sin(u * 21.3 - 1.1) + 0.08 * cos(u * 37.0 + 2.2), 0.03, 0.72)
	return clampf(0.30 + 0.24 * cos(u * 8.6 - 0.9) + 0.16 * sin(u * 19.7 + 2.0) + 0.08 * sin(u * 34.5 - 0.7), 0.03, 0.70)


static func _sunward_peel_y_wave(u: float, z_norm: float, side: float, cap_h: float) -> float:
	return clampf(0.18 + 0.16 * sin(u * 14.5 + side * 1.4) + 0.12 * cos(u * 29.0 - z_norm * 3.2), 0.0, 0.46) * cap_h


# Signed distance in world units for a Sunward jagged peel tear:
# <= 0 belongs to the base hull (including asymmetric jagged dorsal armor overhangs clinging over the open bay),
# > 0 peels away with the detached cap piece.
static func _sunward_peel_field(p: Vector3, peel: Dictionary) -> float:
	var x0: float = float(peel["x0"])
	var x1: float = float(peel["x1"])
	var sx: float = maxf(x1 - x0, 1e-4)
	var u: float = clampf((p.x - x0) / sx, 0.0, 1.0)
	var half_beam: float = maxf(float(peel["half_beam"]), 1e-4)
	var z_norm: float = clampf(p.z / half_beam, -1.0, 1.0)
	var z_abs: float = absf(z_norm)
	var side: float = 1.0 if p.z >= 0.0 else -1.0
	var reach_z: float = _sunward_peel_reach(u, side)
	var end_aft: float = clampf(0.14 + 0.11 * sin(z_norm * 5.2 + 0.9) + 0.06 * cos(z_norm * 11.4 - 0.5), 0.02, 0.30)
	var end_fore: float = clampf(0.14 + 0.11 * cos(z_norm * 4.8 - 1.3) + 0.06 * sin(z_norm * 12.1 + 0.7), 0.02, 0.30)
	var d_flank: float = ((1.0 - reach_z) - z_abs) * half_beam
	var d_aft: float = (u - end_aft) * sx
	var d_fore: float = ((1.0 - end_fore) - u) * sx
	var d_open: float = minf(d_flank, minf(d_aft, d_fore))
	var at_p: Vector3 = peel["at"]
	var n_peel: Vector3 = peel["n_peel"]
	var dy: float = (p - at_p).dot(n_peel)
	var cap_h: float = maxf(float(peel["cap_h"]), 1e-4)
	var flank_mask: float = clampf((z_abs - 0.68) / 0.24, 0.0, 1.0)
	var y_wave: float = _sunward_peel_y_wave(u, z_norm, side, cap_h) * flank_mask
	var d_vert: float = dy - y_wave
	return minf(d_vert, d_open)


static func _sunward_peel_spec(base_pc: Dictionary, cap_pc: Dictionary, br: Dictionary, base_pi: int, cap_pi: int, L: float, abort: CutAbort) -> Dictionary:
	var span_raw: Variant = br["span"]
	var s0: float = 0.0
	var s1: float = 0.0
	if span_raw is Array and (span_raw as Array).size() >= 2:
		var sa: Array = span_raw
		s0 = float(sa[0])
		s1 = float(sa[1])
	elif span_raw is Vector2:
		var sv: Vector2 = span_raw
		s0 = sv.x
		s1 = sv.y
	else:
		return {}
	var x0: float = minf(s0, s1)
	var x1: float = maxf(s0, s1)
	var at_raw: Variant = br.get("at", Vector3.INF)
	var n_raw_v: Variant = br.get("n", Vector3.UP)
	if not (at_raw is Vector3) or not (at_raw as Vector3).is_finite():
		return {}
	var at_p: Vector3 = at_raw
	var n_raw: Vector3 = (n_raw_v as Vector3).normalized() if (n_raw_v is Vector3 and (n_raw_v as Vector3).length_squared() > 1e-8) else Vector3.UP
	var cap_sum := Vector3.ZERO
	var cap_cnt := 0
	var base_sum := Vector3.ZERO
	var base_cnt := 0
	var half_beam: float = 0.0
	var cap_min_n: float = INF
	var cap_max_n: float = -INF
	var base_min_n: float = INF
	var base_max_n: float = -INF
	var pad_x: float = L * 0.02
	for pass_i: int in 2:
		var pc_cur: Dictionary = cap_pc if pass_i == 0 else base_pc
		var surfs: Array = pc_cur["surfs"]
		for si: int in surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return {}
			var sd: Dictionary = surfs[si]
			if not bool(sd.get("skin", false)):
				continue
			var arr_sp: Array = sd["arrays"]
			if arr_sp.size() <= Mesh.ARRAY_VERTEX or not (arr_sp[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var vs: PackedVector3Array = arr_sp[Mesh.ARRAY_VERTEX]
			var step: int = maxi(1, vs.size() >> 12)
			for vi: int in range(0, vs.size(), step):
				var v: Vector3 = vs[vi]
				if not v.is_finite():
					continue
				if v.x >= x0 - pad_x and v.x <= x1 + pad_x:
					half_beam = maxf(half_beam, absf(v.z))
					var hn: float = (v - at_p).dot(n_raw)
					if pass_i == 0:
						if hn < cap_min_n: cap_min_n = hn
						if hn > cap_max_n: cap_max_n = hn
					else:
						if hn < base_min_n: base_min_n = hn
						if hn > base_max_n: base_max_n = hn
				if pass_i == 0:
					cap_sum += v
					cap_cnt += 1
				else:
					base_sum += v
					base_cnt += 1
	if cap_cnt == 0 or base_cnt == 0:
		return {}
	var cap_cen: Vector3 = cap_sum / float(cap_cnt)
	var base_cen: Vector3 = base_sum / float(base_cnt)
	var flip_n: bool = (cap_cen - base_cen).dot(n_raw) < 0.0
	var n_peel: Vector3 = -n_raw if flip_n else n_raw
	var cap_top: float = (-cap_min_n if cap_min_n < INF else -INF) if flip_n else cap_max_n
	var base_bot: float = (-base_max_n if base_max_n > -INF else INF) if flip_n else base_min_n
	var cap_h: float = maxf(cap_top if cap_top > 0.0 else L * 0.025, L * 0.015)
	var bay_depth: float = maxf(-base_bot if base_bot < 0.0 else L * 0.06, L * 0.04)
	half_beam = maxf(half_beam, L * 0.05)
	return {
		"at": at_p,
		"n_peel": n_peel,
		"n_in": -n_peel,
		"x0": x0,
		"x1": x1,
		"half_beam": half_beam,
		"cap_h": cap_h,
		"bay_depth": bay_depth,
		"joint_id": int(br.get("label_joint", -1)),
		"base_pi": base_pi,
		"cap_pi": cap_pi,
	}


# Subdivide and partition a peeled roof skin surface across the jagged overhang tear field so irregular dorsal armor
# tongues transfer cleanly onto the base hull while the central cap peels away.
static func _sunward_peel_transfer_skin(arr: Array, peel: Dictionary, L: float, abort: CutAbort) -> Dictionary:
	if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return {}
	var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var n0: int = vl.size()
	var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if n0 == 0 or idx_in.size() < 3:
		return {}
	var nrm := PackedVector3Array()
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n0:
		nrm = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	var tng := PackedFloat32Array()
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == n0 * 4:
		tng = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
	var uv := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n0:
		uv = (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
	var uv2 := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n0:
		uv2 = (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
	var col := PackedColorArray()
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n0:
		col = (arr[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
	var vf := PackedFloat32Array()
	vf.resize(n0)
	var x0: float = float(peel["x0"]) - L * 0.025
	var x1: float = float(peel["x1"]) + L * 0.025
	for i: int in n0:
		var p: Vector3 = vl[i]
		vf[i] = _sunward_peel_field(p, peel) if (p.is_finite() and p.x >= x0 and p.x <= x1) else 1.0
	var eps: float = maxf(L * 0.018, 1e-4)
	var eps2: float = eps * eps
	var sample_len: float = maxf(L * 0.040, eps * 2.0)
	var mids := {}
	var base_idx := PackedInt32Array()
	var cap_idx := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var cap_limit: int = 24000
	var steps := 0
	for t: int in range(0, idx_in.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
			return {}
		var a0: int = idx_in[t]
		var b0: int = idx_in[t + 1]
		var c0: int = idx_in[t + 2]
		if not _sunward_valid_tri(vl, a0, b0, c0):
			continue
		var pa0: Vector3 = vl[a0]
		var pb0: Vector3 = vl[b0]
		var pc0: Vector3 = vl[c0]
		if maxf(pa0.x, maxf(pb0.x, pc0.x)) < x0 or minf(pa0.x, minf(pb0.x, pc0.x)) > x1:
			cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		var fa0: float = vf[a0]
		var fb0: float = vf[b0]
		var fc0: float = vf[c0]
		if fa0 <= -sample_len and fb0 <= -sample_len and fc0 <= -sample_len:
			base_idx.append(a0); base_idx.append(b0); base_idx.append(c0)
			continue
		if fa0 >= sample_len and fb0 >= sample_len and fc0 >= sample_len:
			cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
		var sa0: bool = fa0 <= 0.0
		if sa0 == (fb0 <= 0.0) and sa0 == (fc0 <= 0.0) and lmax2 <= sample_len * sample_len:
			if sa0:
				base_idx.append(a0); base_idx.append(b0); base_idx.append(c0)
			else:
				cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		if lmax2 < eps2:
			if fa0 + fb0 + fc0 <= 0.0:
				base_idx.append(a0); base_idx.append(b0); base_idx.append(c0)
			else:
				cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
		while not stack.is_empty():
			steps += 1
			if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return {}
			var sn: int = stack.size()
			var a: int = stack[sn - 4]
			var b: int = stack[sn - 3]
			var c: int = stack[sn - 2]
			var depth: int = stack[sn - 1]
			stack.resize(sn - 4)
			if depth >= 4:
				var fm_d: float = _sunward_peel_field((vl[a] + vl[b] + vl[c]) / 3.0, peel)
				if fm_d <= 0.0:
					base_idx.append(a); base_idx.append(b); base_idx.append(c)
				else:
					cap_idx.append(a); cap_idx.append(b); cap_idx.append(c)
				continue
			var marks := 0
			for ei: int in 3:
				var ia: int = a if ei == 0 else (b if ei == 1 else c)
				var ib: int = b if ei == 0 else (c if ei == 1 else a)
				var qa: Vector3 = vl[ia]
				var qb: Vector3 = vl[ib]
				var l2: float = qa.distance_squared_to(qb)
				var key: int = mini(ia, ib) * 16777216 + maxi(ia, ib)
				var got: int = int(mids.get(key, -2))
				if got == -2:
					got = -1
					if l2 >= eps2 and vl.size() - n0 < cap_limit:
						var sa: bool = vf[ia] <= 0.0
						var sb: bool = vf[ib] <= 0.0
						var cross: bool = sa != sb
						if not cross and l2 > sample_len * sample_len:
							var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 6)
							for j: int in range(1, n_chk):
								if (_sunward_peel_field(qa.lerp(qb, float(j) / float(n_chk)), peel) <= 0.0) != sa:
									cross = true
									break
						if cross:
							got = vl.size()
							var mid_p: Vector3 = (qa + qb) * 0.5
							vl.append(mid_p)
							vf.append(_sunward_peel_field(mid_p, peel))
							if not nrm.is_empty():
								var nn: Vector3 = nrm[ia] + nrm[ib]
								nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
							if not tng.is_empty():
								var tv := Vector3(tng[ia * 4] + tng[ib * 4], tng[ia * 4 + 1] + tng[ib * 4 + 1], tng[ia * 4 + 2] + tng[ib * 4 + 2])
								tv = tv.normalized() if tv.length_squared() > 1e-12 else Vector3(tng[ia * 4], tng[ia * 4 + 1], tng[ia * 4 + 2])
								tng.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tng[ia * 4 + 3]]))
							if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
							if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
							if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
					mids[key] = got
				m[ei] = got
				if got >= 0:
					marks += 1
			if marks == 0:
				var fm_0: float = _sunward_peel_field((vl[a] + vl[b] + vl[c]) / 3.0, peel)
				if fm_0 <= 0.0:
					base_idx.append(a); base_idx.append(b); base_idx.append(c)
				else:
					cap_idx.append(a); cap_idx.append(b); cap_idx.append(c)
				continue
			var mab: int = m[0]
			var mbc: int = m[1]
			var mca: int = m[2]
			var kids: Array
			if marks == 3:
				kids = [a, mab, mca, mab, b, mbc, mca, mbc, c, mab, mbc, mca]
			elif marks == 1:
				if mab >= 0: kids = [a, mab, c, mab, b, c]
				elif mbc >= 0: kids = [a, b, mbc, a, mbc, c]
				else: kids = [a, b, mca, mca, b, c]
			elif mca < 0: kids = [mab, b, mbc, a, mab, mbc, a, mbc, c]
			elif mab < 0: kids = [mbc, c, mca, b, mbc, mca, b, mca, a]
			else: kids = [mca, a, mab, c, mca, mab, c, mab, b]
			for ki: int in kids.size():
				stack.append(int(kids[ki]))
				if ki % 3 == 2:
					stack.append(depth + 1)
	var full_arr := arr.duplicate()
	full_arr[Mesh.ARRAY_VERTEX] = vl
	if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
	return {"arr": full_arr, "base_idx": base_idx, "cap_idx": cap_idx}


static func _sunward_compact_raw(arr: Array, keep_idx: PackedInt32Array) -> Array:
	if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
		return arr
	var old_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nv: int = old_v.size()
	var remap := PackedInt32Array()
	remap.resize(nv)
	remap.fill(-1)
	var order := PackedInt32Array()
	var nidx := PackedInt32Array()
	for t: int in range(0, keep_idx.size() - 2, 3):
		var oa: int = keep_idx[t]
		var ob: int = keep_idx[t + 1]
		var oc: int = keep_idx[t + 2]
		if not _sunward_valid_tri(old_v, oa, ob, oc):
			continue
		for o: int in [oa, ob, oc]:
			var m: int = remap[o]
			if m < 0:
				m = order.size()
				remap[o] = m
				order.append(o)
			nidx.append(m)
	var n_ord: int = order.size()
	var na: Array = []
	na.resize(Mesh.ARRAY_MAX)
	var pv := PackedVector3Array()
	pv.resize(n_ord)
	for i: int in n_ord:
		pv[i] = old_v[order[i]]
	na[Mesh.ARRAY_VERTEX] = pv
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv:
		var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var dn := PackedVector3Array()
		dn.resize(n_ord)
		for i: int in n_ord:
			dn[i] = sn[order[i]]
		na[Mesh.ARRAY_NORMAL] = dn
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4:
		var st: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		var dt := PackedFloat32Array()
		dt.resize(n_ord * 4)
		for i: int in n_ord:
			var o4: int = order[i] * 4
			dt[i * 4] = st[o4]; dt[i * 4 + 1] = st[o4 + 1]; dt[i * 4 + 2] = st[o4 + 2]; dt[i * 4 + 3] = st[o4 + 3]
		na[Mesh.ARRAY_TANGENT] = dt
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == nv:
		var su: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var du := PackedVector2Array()
		du.resize(n_ord)
		for i: int in n_ord:
			du[i] = su[order[i]]
		na[Mesh.ARRAY_TEX_UV] = du
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == nv:
		var su2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
		var du2 := PackedVector2Array()
		du2.resize(n_ord)
		for i: int in n_ord:
			du2[i] = su2[order[i]]
		na[Mesh.ARRAY_TEX_UV2] = du2
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv:
		var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var dc := PackedColorArray()
		dc.resize(n_ord)
		for i: int in n_ord:
			dc[i] = sc[order[i]]
		na[Mesh.ARRAY_COLOR] = dc
	na[Mesh.ARRAY_INDEX] = nidx
	return na


# Pry and curl the torn dorsal overhang lip edges upward/outward on welded skin vertices with fold-guard so ripped
# armor tongues read as blasted steel plates rather than flat CAD cutouts.
static func _sunward_curl_peel_rim(pc: Dictionary, peel: Dictionary, is_cap: bool, L: float, abort: CutAbort) -> void:
	var surfs: Array = pc["surfs"]
	var skin_sis := PackedInt32Array()
	for si: int in surfs.size():
		var sd: Dictionary = surfs[si]
		if bool(sd.get("skin", false)):
			skin_sis.append(si)
	if skin_sis.is_empty():
		return
	var x0: float = float(peel["x0"]) - L * 0.02
	var x1: float = float(peel["x1"]) + L * 0.02
	var sx: float = maxf(float(peel["x1"]) - float(peel["x0"]), 1e-4)
	var at_p: Vector3 = peel["at"]
	var n_peel: Vector3 = peel["n_peel"]
	var half_beam: float = maxf(float(peel["half_beam"]), L * 0.05)
	var band: float = maxf(L * 0.028, 1e-4)
	var q_w: float = maxf(L * 0.000001, 1e-6)
	var weld := {}
	var orig := PackedVector3Array()
	var pos := PackedVector3Array()
	var surf_wid: Array = []
	var surf_moved := PackedByteArray()
	surf_moved.resize(skin_sis.size())
	surf_moved.fill(0)
	var surf_dirty := PackedByteArray()
	surf_dirty.resize(skin_sis.size())
	surf_dirty.fill(0)
	var any_moved := false
	var any_dirty := false
	for k: int in skin_sis.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[skin_sis[k]]
		var arr_k: Array = sd["arrays"]
		if arr_k.size() <= Mesh.ARRAY_INDEX or not (arr_k[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr_k[Mesh.ARRAY_INDEX] is PackedInt32Array):
			surf_wid.append(PackedInt32Array())
			continue
		var vs: PackedVector3Array = arr_k[Mesh.ARRAY_VERTEX]
		var idx_k: PackedInt32Array = arr_k[Mesh.ARRAY_INDEX]
		var dirty_k := false
		var wid := PackedInt32Array()
		wid.resize(vs.size())
		wid.fill(-1)
		for vi: int in vs.size():
			var p: Vector3 = vs[vi]
			if not p.is_finite():
				dirty_k = true
				continue
			if p.x < x0 or p.x > x1:
				continue
			var dy: float = (p - at_p).dot(n_peel)
			if dy < -L * 0.003:
				continue
			var fp: float = _sunward_peel_field(p, peel)
			var dist_rim: float = fp if is_cap else -fp
			if dist_rim < -L * 0.004 or dist_rim >= band:
				continue
			var wk := Vector3i(roundi(p.x / q_w), roundi(p.y / q_w), roundi(p.z / q_w))
			var w: int = int(weld.get(wk, -1))
			if w < 0:
				w = orig.size()
				weld[wk] = w
				orig.append(p)
				var tw: float = clampf(1.0 - maxf(dist_rim, 0.0) / band, 0.0, 1.0)
				var cw: float = tw * tw
				var u: float = clampf((p.x - float(peel["x0"])) / sx, 0.0, 1.0)
				var zn: float = clampf(p.z / half_beam, -1.0, 1.0)
				var curl_amp: float = L * (0.008 + 0.013 * (0.5 + 0.5 * sin(u * 17.3 + zn * 5.1))) * cw
				var pry_dir: Vector3 = n_peel if not is_cap else -n_peel * 0.65
				var out_z: float = (1.0 if p.z >= 0.0 else -1.0) * L * 0.004 * cw
				pos.append(p + pry_dir * curl_amp + Vector3(0.0, 0.0, out_z))
				any_moved = true
			wid[vi] = w
			surf_moved[k] = 1
		if not dirty_k:
			for t: int in range(0, idx_k.size() - 2, 3):
				if not _sunward_valid_tri(vs, idx_k[t], idx_k[t + 1], idx_k[t + 2]):
					dirty_k = true
					break
		if dirty_k:
			surf_dirty[k] = 1
			any_dirty = true
		surf_wid.append(wid)
	if not any_moved and not any_dirty:
		return
	var converged := false
	if any_moved:
		var act_wa := PackedInt32Array()
		var act_wb := PackedInt32Array()
		var act_wc := PackedInt32Array()
		var act_oa := PackedVector3Array()
		var act_ob := PackedVector3Array()
		var act_oc := PackedVector3Array()
		var act_n0 := PackedVector3Array()
		var act_a0sq := PackedFloat32Array()
		for k: int in skin_sis.size():
			if surf_moved[k] == 0:
				continue
			var sd: Dictionary = surfs[skin_sis[k]]
			var arr: Array = sd["arrays"]
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, idx.size() - 2, 3):
				var ia: int = idx[t]
				var ib: int = idx[t + 1]
				var ic: int = idx[t + 2]
				if not _sunward_valid_tri(vs, ia, ib, ic):
					surf_dirty[k] = 1
					any_dirty = true
					continue
				var wa: int = wid[ia]
				var wb: int = wid[ib]
				var wc: int = wid[ic]
				if wa < 0 and wb < 0 and wc < 0:
					continue
				var oa: Vector3 = vs[ia]
				var ob: Vector3 = vs[ib]
				var oc: Vector3 = vs[ic]
				var n0: Vector3 = (ob - oa).cross(oc - oa)
				var a0_sq: float = n0.length_squared()
				if not is_finite(a0_sq) or a0_sq <= 1e-22:
					continue
				act_wa.append(wa); act_wb.append(wb); act_wc.append(wc)
				act_oa.append(oa); act_ob.append(ob); act_oc.append(oc)
				act_n0.append(n0); act_a0sq.append(a0_sq)
		for pass_i: int in 24:
			var relax := {}
			for ai: int in act_wa.size():
				var wa: int = act_wa[ai]
				var wb: int = act_wb[ai]
				var wc: int = act_wc[ai]
				var da: Vector3 = (pos[wa] - orig[wa]) if wa >= 0 else Vector3.ZERO
				var db: Vector3 = (pos[wb] - orig[wb]) if wb >= 0 else Vector3.ZERO
				var dc: Vector3 = (pos[wc] - orig[wc]) if wc >= 0 else Vector3.ZERO
				if da == Vector3.ZERO and db == Vector3.ZERO and dc == Vector3.ZERO:
					continue
				var pa: Vector3 = act_oa[ai] + da
				var pb: Vector3 = act_ob[ai] + db
				var pc_v: Vector3 = act_oc[ai] + dc
				var n1: Vector3 = (pb - pa).cross(pc_v - pa)
				var a1_sq: float = n1.length_squared()
				var a0_sq: float = act_a0sq[ai]
				if a1_sq < a0_sq * 0.12 or act_n0[ai].dot(n1) < sqrt(a0_sq * a1_sq) * 0.78:
					if wa >= 0: relax[wa] = true
					if wb >= 0: relax[wb] = true
					if wc >= 0: relax[wc] = true
			if relax.is_empty():
				converged = true
				break
			for w: int in relax:
				pos[w] = orig[w] if pass_i >= 4 else orig[w].lerp(pos[w], 0.5)
	for k: int in skin_sis.size():
		var apply_move: bool = converged and surf_moved[k] != 0
		var need_clean: bool = surf_dirty[k] != 0
		if not apply_move and not need_clean:
			continue
		var sd: Dictionary = surfs[skin_sis[k]]
		var arr: Array = (sd["arrays"] as Array).duplicate()
		var vs: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		if apply_move:
			var wid: PackedInt32Array = surf_wid[k]
			for vi: int in vs.size():
				var w: int = wid[vi]
				if w < 0:
					continue
				var d: Vector3 = pos[w] - orig[w]
				if d != Vector3.ZERO:
					vs[vi] = vs[vi] + d
			arr[Mesh.ARRAY_VERTEX] = vs
		if need_clean:
			var idx_c: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var valid_idx := PackedInt32Array()
			for t: int in range(0, idx_c.size() - 2, 3):
				var ia: int = idx_c[t]
				var ib: int = idx_c[t + 1]
				var ic: int = idx_c[t + 2]
				if _sunward_valid_tri(vs, ia, ib, ic):
					valid_idx.append(ia); valid_idx.append(ib); valid_idx.append(ic)
			arr = _sunward_compact_raw(arr, valid_idx)
		sd["arrays"] = arr


static func _sunward_jagged_joint_face(pc: Dictionary, peel: Dictionary, L: float) -> void:
	var joint_id: int = int(peel["joint_id"])
	if joint_id < 0:
		return
	var surfs: Array = pc["surfs"]
	var x0: float = float(peel["x0"])
	var x1: float = float(peel["x1"])
	var sx: float = maxf(x1 - x0, 1e-4)
	var half_beam: float = maxf(float(peel["half_beam"]), L * 0.05)
	var cap_h: float = maxf(float(peel["cap_h"]), L * 0.015)
	var n_peel: Vector3 = peel["n_peel"]
	var skin_w: float = float(pc.get("wreck_skin", 0.011 * L))
	var rim_band: float = maxf(skin_w * 1.8, L * 0.025)
	var z_inner: float = maxf(half_beam - rim_band, 0.0)
	var z_core: float = maxf(half_beam - rim_band * 1.35, 0.0)
	var x_in0: float = x0 + rim_band
	var x_in1: float = x1 - rim_band
	var remove_jf := {}
	for si: int in surfs.size():
		var sd: Dictionary = surfs[si]
		if not sd.has("joint_face") or int(sd.get("joint", -1)) != joint_id:
			continue
		var arr: Array = (sd["arrays"] as Array).duplicate()
		if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
			continue
		var vs: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var col_raw: Variant = arr[Mesh.ARRAY_COLOR]
		var cols := PackedColorArray()
		if col_raw is PackedColorArray and (col_raw as PackedColorArray).size() == vs.size():
			cols = col_raw
		var kept := PackedInt32Array()
		var kept_rim := PackedInt32Array()
		var dropped_central := false
		for t: int in range(0, idx.size() - 2, 3):
			var ia: int = idx[t]
			var ib: int = idx[t + 1]
			var ic: int = idx[t + 2]
			if not _sunward_valid_tri(vs, ia, ib, ic):
				continue
			var c: Vector3 = (vs[ia] + vs[ib] + vs[ic]) / 3.0
			# Issue 2966 r3: hollow out any central joint_face sheet spanning the open room bay so the
			# solid flat slag tarp never seals shut the authored interior rooms below; keep only the
			# narrow outer hull-thickness forged rim ring hugging the perimeter.
			var in_center_x: bool = x_in1 > x_in0 and c.x > x_in0 and c.x < x_in1
			var has_rim_v: bool = not cols.is_empty() and (cols[ia].g > 0.75 or cols[ib].g > 0.75 or cols[ic].g > 0.75)
			if in_center_x and z_inner > 0.0 and absf(c.z) < z_inner and not has_rim_v:
				dropped_central = true
				continue
			if in_center_x and z_core > 0.0 and absf(c.z) < z_core:
				dropped_central = true
				continue
			kept_rim.append(ia); kept_rim.append(ib); kept_rim.append(ic)
			# Drop straight strip faces buried deep inside a kept jagged overhang tongue.
			if _sunward_peel_field(c, peel) > -L * 0.014:
				kept.append(ia); kept.append(ib); kept.append(ic)
		var use_idx: PackedInt32Array = kept
		if use_idx.size() < maxi(9, kept_rim.size() / 5):
			use_idx = kept_rim
		if use_idx.is_empty():
			if dropped_central:
				remove_jf[si] = true
			continue
		arr = _sunward_compact_raw(arr, use_idx)
		vs = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		for vi: int in vs.size():
			var p: Vector3 = vs[vi]
			if not p.is_finite():
				continue
			var u: float = clampf((p.x - x0) / sx, 0.0, 1.0)
			var zn: float = clampf(p.z / half_beam, -1.0, 1.0)
			var side: float = 1.0 if p.z >= 0.0 else -1.0
			var yw: float = _sunward_peel_y_wave(u, zn, side, cap_h)
			vs[vi] = p + n_peel * (yw * 0.65)
		arr[Mesh.ARRAY_VERTEX] = vs
		sd["arrays"] = arr
	if not remove_jf.is_empty():
		var next_surfs: Array = []
		for si: int in surfs.size():
			if not remove_jf.has(si):
				next_surfs.append(surfs[si])
		pc["surfs"] = next_surfs


# Evaluate signed distance to Sunward interior blast craters (upper deck blowouts) and snapped rib gaps inside a peel bay.
# Negative = blasted away (carved out); positive = surviving structure.
static func _sunward_peel_blast_sdf(p: Vector3, peel: Dictionary, is_vertical_rib: bool) -> float:
	var x0: float = float(peel["x0"])
	var x1: float = float(peel["x1"])
	var sx: float = maxf(x1 - x0, 1e-4)
	var half_beam: float = maxf(float(peel["half_beam"]), 1e-4)
	var bay_d: float = maxf(float(peel["bay_depth"]), 1e-4)
	if p.x < x0 - sx * 0.04 or p.x > x1 + sx * 0.04:
		return 1.0
	var at_p: Vector3 = peel["at"]
	var n_in: Vector3 = peel["n_in"]
	var into: float = (p - at_p).dot(n_in)
	var u: float = clampf((p.x - x0) / sx, 0.0, 1.0)
	var zn: float = clampf(p.z / half_beam, -1.0, 1.0)
	var best: float = 1.0
	if is_vertical_rib:
		# Snap asymmetric jagged chunks out of the upper 58% of exposed ribs/bulkheads so neighboring ribs break
		# on opposing sides and leave uneven bent girder stubs instead of intact parallel crossbars.
		if into < -bay_d * 0.20 or into > bay_d * 0.58:
			return 1.0
		var rib_bin: float = floorf(u * 5.0 + 0.35)
		var z_cen: float = 0.26 * sin(rib_bin * 2.3 + 0.7) * half_beam
		var z_rad: float = (0.30 + 0.14 * (0.5 + 0.5 * cos(rib_bin * 3.1 - 0.4))) * half_beam
		var jag_r: float = 0.22 * sin(p.x * 19.0 / maxf(sx, 0.1) + p.y * 17.0 / maxf(bay_d, 0.1)) \
			+ 0.14 * cos(p.z * 14.0 / maxf(half_beam, 0.1) - p.y * 23.0 / maxf(bay_d, 0.1))
		var d_z: float = absf(p.z - z_cen) - z_rad * (1.0 + jag_r)
		var d_depth: float = into - bay_d * (0.46 + 0.12 * sin(u * 13.0 + zn * 4.5))
		best = maxf(d_z, d_depth)
		return best
	# Horizontal/upper deck and room-box lid blowout craters (top 44% of exposed bay depth,
	# leaving lower sub-decks, magazine racks, gun hoists, and ribs clearly visible beneath).
	if into < -bay_d * 0.20 or into > bay_d * 0.46:
		return 1.0
	var c1_x: float = lerpf(x0, x1, 0.38)
	var c1_z: float = half_beam * 0.06
	var rx1: float = sx * 0.31
	var rz1: float = half_beam * 0.58
	var dx1: float = (p.x - c1_x) / rx1
	var dz1: float = (p.z - c1_z) / rz1
	var ang1: float = atan2(dz1, dx1)
	var rad1: float = sqrt(dx1 * dx1 + dz1 * dz1)
	var jag1: float = 1.0 + 0.24 * sin(ang1 * 3.0 + 0.7) + 0.15 * cos(ang1 * 5.0 - 1.2) + 0.08 * sin(ang1 * 8.0 + 2.1)
	var d1: float = (rad1 - jag1) * minf(rx1, rz1)
	var c2_x: float = lerpf(x0, x1, 0.75)
	var c2_z: float = -half_beam * 0.18
	var rx2: float = sx * 0.24
	var rz2: float = half_beam * 0.44
	var dx2: float = (p.x - c2_x) / rx2
	var dz2: float = (p.z - c2_z) / rz2
	var ang2: float = atan2(dz2, dx2)
	var rad2: float = sqrt(dx2 * dx2 + dz2 * dz2)
	var jag2: float = 1.0 + 0.22 * cos(ang2 * 3.0 - 0.9) + 0.14 * sin(ang2 * 6.0 + 1.4)
	var d2: float = (rad2 - jag2) * minf(rx2, rz2)
	var d_xy: float = minf(d1, d2)
	var d_dep: float = into - bay_d * (0.40 + 0.06 * sin(u * 15.0 - zn * 5.0))
	return maxf(d_xy, d_dep)


# Evaluate jagged blast notches along transverse break edges for exposed decks & upper edge cross-beams,
# plus a ragged central breach opening through solid transverse bulkheads sitting flush on a split face.
static func _sunward_break_blast_sdf(p: Vector3, plan: Dictionary, L: float, is_vertical_rib: bool, faction: String = "", hbox: AABB = AABB()) -> float:
	var breaks: Array = plan.get("breaks", [])
	var best: float = 1.0
	var is_meridian: bool = faction == "meridian"
	var max_reach: float = L * ((0.038 if is_meridian else 0.044) if is_vertical_rib else (0.056 if is_meridian else 0.068))
	var has_hbox: bool = hbox.size.y > 0.05 and hbox.size.z > 0.05
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		var f: float = absf(_sunward_break_dist(br, p))
		if f > max_reach * 1.35:
			continue
		if is_vertical_rib and f < L * (0.042 if is_meridian else 0.036):
			# Issue 2966 r3 / 4103: blow a jagged central aperture through a solid transverse bulkhead sitting
			# right on the split face while keeping the perimeter structural rib ring and stanchions intact.
			var ry: float = maxf(L * 0.030, 0.25)
			var rz: float = maxf(L * 0.056, 0.45)
			var cy_b: float = L * 0.005
			var cz_b: float = -L * 0.006 * (1.0 if (bi & 1) == 0 else -1.0)
			if is_meridian and has_hbox:
				# Wide Meridian decks/bulkheads scale the central blast aperture to the hull cross-section
				# while preserving the outer structural stanchion ring and modular frame edges.
				ry = maxf(ry, hbox.size.y * 0.24)
				rz = maxf(rz, hbox.size.z * 0.30)
				cy_b = hbox.get_center().y
			var dy_b: float = (p.y - cy_b) / ry
			var dz_b: float = (p.z - cz_b) / rz
			var ang_b: float = atan2(dz_b, dy_b)
			var rad_b: float = sqrt(dy_b * dy_b + dz_b * dz_b)
			var jag_b: float = (1.0 + 0.16 * sin(ang_b * 4.0 + float(bi) * 1.3) + 0.10 * cos(ang_b * 6.0 - 0.8)) if is_meridian \
				else (1.0 + 0.24 * sin(ang_b * 3.0 + float(bi) * 1.3) + 0.15 * cos(ang_b * 5.0 - 0.8))
			var d_open_b: float = (rad_b - jag_b) * minf(ry, rz)
			best = minf(best, maxf(d_open_b, f - L * (0.042 if is_meridian else 0.036)))
		var k: float = 18.0 / maxf(L, 0.1)
		var wave: float = 0.5 + 0.5 * sin(p.z * k * 1.1 + p.y * k * 0.9 + float(bi) * 1.7)
		var wave2: float = 0.5 + 0.5 * cos(p.z * k * 2.3 - p.y * k * 1.4 + 0.6)
		var notch_gate: float = wave * 0.65 + wave2 * 0.35
		if notch_gate < 0.58:
			continue
		var reach: float = max_reach * clampf((notch_gate - 0.58) / 0.42, 0.0, 1.0)
		best = minf(best, f - reach)
	return best


static func _sunward_carve_sdf(p: Vector3, plan: Dictionary, peel_zones: Array, L: float, is_vertical_rib: bool, cut_mode: bool, faction: String = "", hbox: AABB = AABB()) -> float:
	var best: float = 1.0
	for pi: int in peel_zones.size():
		var peel_zone: Dictionary = peel_zones[pi]
		best = minf(best, _sunward_peel_blast_sdf(p, peel_zone, is_vertical_rib))
	if not cut_mode or peel_zones.is_empty():
		best = minf(best, _sunward_break_blast_sdf(p, plan, L, is_vertical_rib, faction, hbox))
	return best


# Refine and carve jagged blown-out deck craters and snapped rib gaps on one open-bay interior surface.
static func _sunward_carve_interior_surface(arr: Array, plan: Dictionary, peel_zones: Array, hbox: AABB, L: float, cut_mode: bool, abort: CutAbort, faction: String = "") -> Array:
	if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return arr
	var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var n0: int = vl.size()
	var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if n0 == 0 or idx_in.size() < 3:
		return arr
	var has_peel: bool = not peel_zones.is_empty()
	var breaks: Array = plan.get("breaks", [])
	var break_xs := PackedFloat32Array()
	for bi: int in breaks.size():
		var br_chk: Dictionary = breaks[bi]
		if not br_chk.has("parent") and not br_chk.has("span"):
			var at_chk: Variant = br_chk.get("at", Vector3.INF)
			if at_chk is Vector3 and (at_chk as Vector3).is_finite():
				break_xs.append((at_chk as Vector3).x)
	var has_transverse: bool = not break_xs.is_empty()
	if not has_peel and not has_transverse:
		return arr
	if cut_mode and not has_peel and idx_in.size() < 12:
		return arr
	var peel_x0: float = INF
	var peel_x1: float = -INF
	for pzi: int in peel_zones.size():
		var pz: Dictionary = peel_zones[pzi]
		peel_x0 = minf(peel_x0, float(pz["x0"]) - L * 0.03)
		peel_x1 = maxf(peel_x1, float(pz["x1"]) + L * 0.03)
	var break_pad: float = L * 0.14
	var nrm := PackedVector3Array()
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n0:
		nrm = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	var tng := PackedFloat32Array()
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == n0 * 4:
		tng = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
	var uv := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n0:
		uv = (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
	var uv2 := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n0:
		uv2 = (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
	var col := PackedColorArray()
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n0:
		col = (arr[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
	var eps: float = maxf(L * 0.018, 1e-4)
	var eps2: float = eps * eps
	var sample_len: float = maxf(L * 0.040, eps * 2.0)
	var out_idx := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var cap_limit: int = 18000
	var carved_any := false
	var dropped_invalid := false
	var steps := 0
	var h_mid_y: float = hbox.get_center().y
	var cache_deck := PackedFloat32Array()
	cache_deck.resize(n0)
	cache_deck.fill(INF)
	var cache_rib := PackedFloat32Array()
	cache_rib.resize(n0)
	cache_rib.fill(INF)
	for t: int in range(0, idx_in.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
			return arr
		var a0: int = idx_in[t]
		var b0: int = idx_in[t + 1]
		var c0: int = idx_in[t + 2]
		if not _sunward_valid_tri(vl, a0, b0, c0):
			dropped_invalid = true
			continue
		var pa0: Vector3 = vl[a0]
		var pb0: Vector3 = vl[b0]
		var pc0: Vector3 = vl[c0]
		# Fast X-span reject before normal/SDF math: skip triangles outside every peel bay and break slab.
		var t_lo_x: float = minf(pa0.x, minf(pb0.x, pc0.x))
		var t_hi_x: float = maxf(pa0.x, maxf(pb0.x, pc0.x))
		var active_x: bool = has_peel and t_hi_x >= peel_x0 and t_lo_x <= peel_x1
		if not active_x and has_transverse:
			for bxi: int in break_xs.size():
				var bx: float = break_xs[bxi]
				if t_hi_x >= bx - break_pad and t_lo_x <= bx + break_pad:
					active_x = true
					break
		if not active_x:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var gn: Vector3 = (pb0 - pa0).cross(pc0 - pa0)
		var g_len2: float = gn.length_squared()
		if not is_finite(g_len2) or g_len2 <= 1e-22:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var unit_n: Vector3 = gn / sqrt(g_len2)
		var is_vert_rib: bool = absf(unit_n.x) > 0.45
		var is_horiz_deck: bool = absf(unit_n.y) > 0.45
		if not is_vert_rib and not is_horiz_deck:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		# In cut mode (Vigil), only notch upper decks above mid-height so lower decks stay densely packed,
		# while vertical transverse bulkheads sitting flush on the split plane still open through the center.
		if cut_mode and not has_peel and not is_vert_rib and ((pa0.y + pb0.y + pc0.y) / 3.0) < h_mid_y - L * 0.015:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var cache: PackedFloat32Array = cache_rib if is_vert_rib else cache_deck
		var fa: float = cache[a0]
		if fa == INF:
			fa = _sunward_carve_sdf(pa0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
			cache[a0] = fa
		var fb: float = cache[b0]
		if fb == INF:
			fb = _sunward_carve_sdf(pb0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
			cache[b0] = fb
		var fc: float = cache[c0]
		if fc == INF:
			fc = _sunward_carve_sdf(pc0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
			cache[c0] = fc
		var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
		var sa0_c: bool = fa <= 0.0
		if sa0_c == (fb <= 0.0) and sa0_c == (fc <= 0.0) and lmax2 <= sample_len * sample_len:
			if not sa0_c:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			else:
				carved_any = true
			continue
		if fa > sample_len and fb > sample_len and fc > sample_len and lmax2 < sample_len * sample_len * 4.0:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		if fa < -sample_len and fb < -sample_len and fc < -sample_len and lmax2 < sample_len * sample_len * 4.0:
			carved_any = true
			continue
		if lmax2 < eps2:
			if fa + fb + fc > 0.0:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			else:
				carved_any = true
			continue
		stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
		while not stack.is_empty():
			steps += 1
			if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return arr
			var sn: int = stack.size()
			var a: int = stack[sn - 4]
			var b: int = stack[sn - 3]
			var c: int = stack[sn - 2]
			var depth: int = stack[sn - 1]
			stack.resize(sn - 4)
			var qa_c: Vector3 = vl[a]
			var qb_c: Vector3 = vl[b]
			var qc_c: Vector3 = vl[c]
			if depth >= 4:
				if _sunward_carve_sdf((qa_c + qb_c + qc_c) / 3.0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox) > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var s_a: float = cache[a]
			if s_a == INF:
				s_a = _sunward_carve_sdf(qa_c, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				cache[a] = s_a
			var s_b: float = cache[b]
			if s_b == INF:
				s_b = _sunward_carve_sdf(qb_c, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				cache[b] = s_b
			var s_c: float = cache[c]
			if s_c == INF:
				s_c = _sunward_carve_sdf(qc_c, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				cache[c] = s_c
			var marks := 0
			for ei: int in 3:
				var ia: int = a if ei == 0 else (b if ei == 1 else c)
				var ib: int = b if ei == 0 else (c if ei == 1 else a)
				var sa: float = s_a if ei == 0 else (s_b if ei == 1 else s_c)
				var sb: float = s_b if ei == 0 else (s_c if ei == 1 else s_a)
				var qa: Vector3 = vl[ia]
				var qb: Vector3 = vl[ib]
				var l2: float = qa.distance_squared_to(qb)
				var got: int = -1
				if l2 >= eps2 and vl.size() - n0 < cap_limit:
					var cross: bool = (sa <= 0.0) != (sb <= 0.0)
					var mid_s: float = INF
					if not cross and l2 > sample_len * sample_len:
						var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 6)
						for j_chk: int in range(1, n_chk):
							var tj: float = float(j_chk) / float(n_chk)
							var sj: float = _sunward_carve_sdf(qa.lerp(qb, tj), plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
							if j_chk * 2 == n_chk:
								mid_s = sj
							if (sj <= 0.0) != (sa <= 0.0):
								cross = true
								break
					if cross:
						got = vl.size()
						var mid_p: Vector3 = (qa + qb) * 0.5
						vl.append(mid_p)
						if mid_s == INF:
							mid_s = _sunward_carve_sdf(mid_p, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
						cache_deck.append(mid_s if not is_vert_rib else INF)
						cache_rib.append(mid_s if is_vert_rib else INF)
						if not nrm.is_empty():
							var nn: Vector3 = nrm[ia] + nrm[ib]
							nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
						if not tng.is_empty():
							var tv := Vector3(tng[ia * 4] + tng[ib * 4], tng[ia * 4 + 1] + tng[ib * 4 + 1], tng[ia * 4 + 2] + tng[ib * 4 + 2])
							tv = tv.normalized() if tv.length_squared() > 1e-12 else Vector3(tng[ia * 4], tng[ia * 4 + 1], tng[ia * 4 + 2])
							tng.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tng[ia * 4 + 3]]))
						if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
						if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
						if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
				m[ei] = got
				if got >= 0:
					marks += 1
			if marks == 0:
				var cm_s: float = _sunward_carve_sdf((qa_c + qb_c + qc_c) / 3.0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				if cm_s > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var mab: int = m[0]
			var mbc: int = m[1]
			var mca: int = m[2]
			var kids: Array
			if marks == 3:
				kids = [a, mab, mca, mab, b, mbc, mca, mbc, c, mab, mbc, mca]
			elif marks == 1:
				if mab >= 0: kids = [a, mab, c, mab, b, c]
				elif mbc >= 0: kids = [a, b, mbc, a, mbc, c]
				else: kids = [a, b, mca, mca, b, c]
			elif mca < 0: kids = [mab, b, mbc, a, mab, mbc, a, mbc, c]
			elif mab < 0: kids = [mbc, c, mca, b, mbc, mca, b, mca, a]
			else: kids = [mca, a, mab, c, mca, mab, c, mab, b]
			for ki: int in kids.size():
				stack.append(int(kids[ki]))
				if ki % 3 == 2:
					stack.append(depth + 1)
	if not carved_any and not dropped_invalid:
		return arr
	var full_arr := arr.duplicate()
	full_arr[Mesh.ARRAY_VERTEX] = vl
	if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
	return _sunward_compact_raw(full_arr, out_idx)


# Issue 4103: worker-safe Internal End-Cap Breach pass for open-bay pieces carrying real rooms.
# Some modular hulls (such as Meridian H8_23, H9_23, H10_23) bake closed solid module end-caps or flush
# inside_skin diaphragms directly on transverse seam joins, hiding real room geometry behind flat opaque walls.
# For each touching piece pair across a transverse break, compute the narrower shared interior cross-section
# (intersecting pc's nearby rooms with both pieces' intact hull envelopes inset by wreck_skin) and jaggedly
# carve only buried transverse (|nx| > 0.85) skin and room_finish triangles within [-0.015 L, +0.045 L].
# Genuine exterior step faces outside the opposing piece (e.g. H8_23 BLOCK shoulders, H9_23 canyon aft wall,
# H10_23 twin-rail gap and wedge rail steps) lie outside the shared cross-section and stay untouched.
static func _end_cap_break_x(br: Dictionary, z: float, bx: float) -> float:
	if br.has("path"):
		return _break_x(br, z)
	if not bool(br.get("skew_end_cap", false)):
		return bx
	var at: Vector3 = br["at"]
	var n: Vector3 = br["n"]
	var side: Vector3 = br["side"]
	var k: float = float(br.get("k", 0.0))
	var zk: float = float(br.get("zk", 0.0))
	var dz: float = z - at.z
	var nx: float = n.x
	if absf(nx) < 0.2:
		return bx
	var d1: float = nx - k * side.x
	var dx1: float = (-dz * n.z + k * (dz * side.z - zk)) / d1 if absf(d1) > 1e-4 else 0.0
	if dx1 * side.x + dz * side.z - zk >= 0.0:
		return at.x + dx1
	var d2: float = nx + k * side.x
	var dx2: float = (-dz * n.z - k * (dz * side.z - zk)) / d2 if absf(d2) > 1e-4 else 0.0
	return at.x + dx2


static func _end_cap_outer_clearance(tm: TriangleMesh, q: Vector3, skin_w: float, max_need: float = INF) -> float:
	var min_clear: float = INF
	var solid_cap: float = maxf(skin_w * 1.65, 0.02)
	for d: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
		var hit: Dictionary = tm.intersect_ray(q, d)
		if hit.is_empty():
			return -1.0
		var hp: Vector3 = hit["position"]
		var dist: float = (hp - q).dot(d)
		# On SOLIDIFY double-walled hulls the first hit is the inner skin already inset by wreck_skin;
		# probe just past it only when dist is below the breach margin so deep interior points skip extra rays.
		if dist < max_need:
			var outer_hit: Dictionary = tm.intersect_ray(hp + d * 0.002, d)
			if not outer_hit.is_empty():
				var extra: float = ((outer_hit["position"] as Vector3) - hp).dot(d)
				if extra > 0.0 and extra <= solid_cap:
					dist += extra
		if dist < min_clear:
			min_clear = dist
	return min_clear


static func _end_cap_breach_sdf(p: Vector3, spec: Dictionary) -> float:
	var y_lo: float = float(spec["y_lo"])
	var y_hi: float = float(spec["y_hi"])
	var z_lo: float = float(spec["z_lo"])
	var z_hi: float = float(spec["z_hi"])
	var box_d: float = minf(minf(p.y - y_lo, y_hi - p.y), minf(p.z - z_lo, z_hi - p.z))
	var clear: float = box_d
	var grid: PackedFloat32Array = spec["grid"]
	if not grid.is_empty():
		var ny: int = int(spec["ny"])
		var nz: int = int(spec["nz"])
		var u: float = clampf((p.y - y_lo) / maxf(y_hi - y_lo, 1e-5), 0.0, 1.0) * float(ny - 1)
		var v: float = clampf((p.z - z_lo) / maxf(z_hi - z_lo, 1e-5), 0.0, 1.0) * float(nz - 1)
		var iy0: int = clampi(int(floor(u)), 0, ny - 2)
		var iz0: int = clampi(int(floor(v)), 0, nz - 2)
		var fu: float = u - float(iy0)
		var fv: float = v - float(iz0)
		var g00: float = grid[iy0 * nz + iz0]
		var g01: float = grid[iy0 * nz + iz0 + 1]
		var g10: float = grid[(iy0 + 1) * nz + iz0]
		var g11: float = grid[(iy0 + 1) * nz + iz0 + 1]
		var g_clear: float = lerpf(lerpf(g00, g01, fv), lerpf(g10, g11, fv), fu)
		clear = minf(box_d, g_clear)
	var jag_amp: float = float(spec["jag_amp"])
	var k_j: float = float(spec["k_j"])
	var phase: float = float(spec["phase"])
	var jag: float = jag_amp * (
		0.55 * sin(p.z * k_j * 1.3 + p.y * k_j * 0.9 + phase)
		+ 0.30 * cos(p.z * k_j * 2.7 - p.y * k_j * 1.8 - phase * 0.7)
		+ 0.15 * sin(p.y * k_j * 3.9 + p.z * k_j * 2.1 + phase * 1.3)
	)
	# Negative = carved away (inside buried breach); positive = preserved hull / jagged rim collar.
	return jag - clear


static func _end_cap_carve_surface(arr: Array, specs: Array, L: float, normal_min: float, abort: CutAbort) -> Dictionary:
	if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return {"changed": false, "arr": arr}
	var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var n0: int = vl.size()
	var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if n0 == 0 or idx_in.size() < 3:
		return {"changed": false, "arr": arr}
	var nrm := PackedVector3Array()
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n0:
		nrm = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	var tng := PackedFloat32Array()
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == n0 * 4:
		tng = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
	var uv := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n0:
		uv = (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
	var uv2 := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n0:
		uv2 = (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
	var col := PackedColorArray()
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n0:
		col = (arr[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
	var eps: float = maxf(L * 0.014, 1e-4)
	var eps2: float = eps * eps
	var sample_len: float = maxf(L * 0.036, eps * 2.0)
	var out_idx := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var cap_limit: int = 16000
	var carved_any := false
	var steps := 0
	var d_lo: float = -L * 0.015
	var d_hi: float = L * 0.055
	for t: int in range(0, idx_in.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
			return {"changed": false, "arr": arr}
		var a0: int = idx_in[t]
		var b0: int = idx_in[t + 1]
		var c0: int = idx_in[t + 2]
		if not _sunward_valid_tri(vl, a0, b0, c0):
			continue
		var pa0: Vector3 = vl[a0]
		var pb0: Vector3 = vl[b0]
		var pc0: Vector3 = vl[c0]
		var gn: Vector3 = (pb0 - pa0).cross(pc0 - pa0)
		var g_len2: float = gn.length_squared()
		if not is_finite(g_len2) or g_len2 <= 1e-22:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var unit_n: Vector3 = gn / sqrt(g_len2)
		if absf(unit_n.x) <= normal_min:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var cen0: Vector3 = (pa0 + pb0 + pc0) / 3.0
		var hit_spec: Dictionary = {}
		for si: int in specs.size():
			var sp: Dictionary = specs[si]
			var br: Dictionary = sp["br"]
			var in_s: float = float(sp["inward_sign"])
			var d_bx: float = (cen0.x - float(sp["bx"])) * in_s
			var d_br: float = d_bx
			var in_seam := false
			if br.has("path"):
				d_br = (cen0.x - _break_x(br, cen0.z)) * in_s
			elif bool(br.get("skew_end_cap", false)):
				d_br = _break_f(br, cen0) * in_s
				if br.has("seam_x"):
					var d_seam: float = (cen0.x - float(br["seam_x"])) * in_s
					in_seam = d_seam >= d_lo and d_seam <= d_hi
			var in_band: bool = (d_bx >= d_lo and d_bx <= d_hi) or (d_br >= d_lo and d_br <= d_hi) or in_seam
			if not in_band:
				continue
			var t_ylo: float = minf(pa0.y, minf(pb0.y, pc0.y))
			var t_yhi: float = maxf(pa0.y, maxf(pb0.y, pc0.y))
			var t_zlo: float = minf(pa0.z, minf(pb0.z, pc0.z))
			var t_zhi: float = maxf(pa0.z, maxf(pb0.z, pc0.z))
			if t_yhi < float(sp["y_lo"]) or t_ylo > float(sp["y_hi"]) or t_zhi < float(sp["z_lo"]) or t_zlo > float(sp["z_hi"]):
				continue
			hit_spec = sp
			break
		if hit_spec.is_empty():
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var fa: float = _end_cap_breach_sdf(pa0, hit_spec)
		var fb: float = _end_cap_breach_sdf(pb0, hit_spec)
		var fc: float = _end_cap_breach_sdf(pc0, hit_spec)
		var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
		if fa <= 0.0 and fb <= 0.0 and fc <= 0.0 and lmax2 <= sample_len * sample_len:
			carved_any = true
			continue
		if fa > sample_len and fb > sample_len and fc > sample_len and lmax2 <= sample_len * sample_len * 4.0:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		if lmax2 < eps2:
			if _end_cap_breach_sdf(cen0, hit_spec) > 0.0:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			else:
				carved_any = true
			continue
		stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
		while not stack.is_empty():
			steps += 1
			if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return {"changed": false, "arr": arr}
			var sn: int = stack.size()
			var a: int = stack[sn - 4]
			var b: int = stack[sn - 3]
			var c: int = stack[sn - 2]
			var depth: int = stack[sn - 1]
			stack.resize(sn - 4)
			var qa_c: Vector3 = vl[a]
			var qb_c: Vector3 = vl[b]
			var qc_c: Vector3 = vl[c]
			if depth >= 4:
				if _end_cap_breach_sdf((qa_c + qb_c + qc_c) / 3.0, hit_spec) > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var s_a: float = _end_cap_breach_sdf(qa_c, hit_spec)
			var s_b: float = _end_cap_breach_sdf(qb_c, hit_spec)
			var s_c: float = _end_cap_breach_sdf(qc_c, hit_spec)
			var marks := 0
			for ei: int in 3:
				var ia: int = a if ei == 0 else (b if ei == 1 else c)
				var ib: int = b if ei == 0 else (c if ei == 1 else a)
				var sa: float = s_a if ei == 0 else (s_b if ei == 1 else s_c)
				var sb: float = s_b if ei == 0 else (s_c if ei == 1 else s_a)
				var qa: Vector3 = vl[ia]
				var qb: Vector3 = vl[ib]
				var l2: float = qa.distance_squared_to(qb)
				var got: int = -1
				if l2 >= eps2 and vl.size() - n0 < cap_limit:
					var cross: bool = (sa <= 0.0) != (sb <= 0.0)
					if not cross and l2 > sample_len * sample_len:
						var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 8)
						for j_chk: int in range(1, n_chk):
							var sj: float = _end_cap_breach_sdf(qa.lerp(qb, float(j_chk) / float(n_chk)), hit_spec)
							if (sj <= 0.0) != (sa <= 0.0):
								cross = true
								break
					if cross:
						got = vl.size()
						vl.append((qa + qb) * 0.5)
						if not nrm.is_empty():
							var nn: Vector3 = nrm[ia] + nrm[ib]
							nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
						if not tng.is_empty():
							var tv := Vector3(tng[ia * 4] + tng[ib * 4], tng[ia * 4 + 1] + tng[ib * 4 + 1], tng[ia * 4 + 2] + tng[ib * 4 + 2])
							tv = tv.normalized() if tv.length_squared() > 1e-12 else Vector3(tng[ia * 4], tng[ia * 4 + 1], tng[ia * 4 + 2])
							tng.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tng[ia * 4 + 3]]))
						if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
						if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
						if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
				m[ei] = got
				if got >= 0:
					marks += 1
			if marks == 0:
				if _end_cap_breach_sdf((qa_c + qb_c + qc_c) / 3.0, hit_spec) > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var mab: int = m[0]
			var mbc: int = m[1]
			var mca: int = m[2]
			var kids: Array
			if marks == 3:
				kids = [a, mab, mca, mab, b, mbc, mca, mbc, c, mab, mbc, mca]
			elif marks == 1:
				if mab >= 0: kids = [a, mab, c, mab, b, c]
				elif mbc >= 0: kids = [a, b, mbc, a, mbc, c]
				else: kids = [a, b, mca, mca, b, c]
			elif mca < 0: kids = [mab, b, mbc, a, mab, mbc, a, mbc, c]
			elif mab < 0: kids = [mbc, c, mca, b, mbc, mca, b, mca, a]
			else: kids = [mca, a, mab, c, mca, mab, c, mab, b]
			for ki: int in kids.size():
				stack.append(int(kids[ki]))
				if ki % 3 == 2:
					stack.append(depth + 1)
	if not carved_any:
		return {"changed": false, "arr": arr}
	if out_idx.is_empty():
		return {"changed": true, "arr": []}
	var full_arr := arr.duplicate()
	full_arr[Mesh.ARRAY_VERTEX] = vl
	if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
	return {"changed": true, "arr": _sunward_compact_raw(full_arr, out_idx)}


static func _end_cap_has_candidate(pc: Dictionary, br: Dictionary, bx: float, inward_sign: float, y_lo: float, y_hi: float, z_lo: float, z_hi: float, L: float) -> bool:
	var d_lo: float = -L * 0.015
	var d_hi: float = L * 0.055
	var has_path: bool = br.has("path")
	var skew_cap: bool = not has_path and bool(br.get("skew_end_cap", false))
	for sd: Dictionary in pc["surfs"]:
		var is_skin: bool = bool(sd.get("skin", false))
		var is_liner: bool = bool(sd.get("room_finish", false)) and not sd.has("joint_face")
		if not is_skin and not is_liner:
			continue
		var arr: Array = sd["arrays"]
		if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
			continue
		var vl: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var nv: int = vl.size()
		for t: int in range(0, idx.size() - 2, 3):
			var ia: int = idx[t]
			var ib: int = idx[t + 1]
			var ic: int = idx[t + 2]
			if ia < 0 or ib < 0 or ic < 0 or ia >= nv or ib >= nv or ic >= nv:
				continue
			var pa: Vector3 = vl[ia]
			var pb: Vector3 = vl[ib]
			var pc_v: Vector3 = vl[ic]
			var cen: Vector3 = (pa + pb + pc_v) / 3.0
			var d_bx: float = (cen.x - bx) * inward_sign
			var d_br: float = (cen.x - _break_x(br, cen.z)) * inward_sign if has_path else (_break_f(br, cen) * inward_sign if skew_cap else d_bx)
			var in_seam := false
			if skew_cap and br.has("seam_x"):
				var d_seam: float = (cen.x - float(br["seam_x"])) * inward_sign
				in_seam = d_seam >= d_lo and d_seam <= d_hi
			if not ((d_bx >= d_lo and d_bx <= d_hi) or (d_br >= d_lo and d_br <= d_hi) or in_seam):
				continue
			if maxf(pa.y, maxf(pb.y, pc_v.y)) < y_lo or minf(pa.y, minf(pb.y, pc_v.y)) > y_hi:
				continue
			if maxf(pa.z, maxf(pb.z, pc_v.z)) < z_lo or minf(pa.z, minf(pb.z, pc_v.z)) > z_hi:
				continue
			var gn: Vector3 = (pb - pa).cross(pc_v - pa)
			var g_len2: float = gn.length_squared()
			if g_len2 > 1e-22 and absf(gn.x) > 0.85 * sqrt(g_len2):
				return true
	return false


static func _end_cap_break_slab_tm(pieces: Array, br: Dictionary, bx: float, L: float, fallback: TriangleMesh, abort: CutAbort) -> TriangleMesh:
	var x_lo: float = bx
	var x_hi: float = bx
	if br.has("path") and br["path"] is PackedVector2Array:
		for pt_p: Vector2 in br["path"]:
			if pt_p.x < x_lo: x_lo = pt_p.x
			if pt_p.x > x_hi: x_hi = pt_p.x
	elif bool(br.get("skew_end_cap", false)):
		if br.has("seam_x"):
			var sx_s: float = float(br["seam_x"])
			if sx_s < x_lo:
				x_lo = sx_s
			if sx_s > x_hi:
				x_hi = sx_s
		var cz_s: float = float(br.get("cz", (br["at"] as Vector3).z))
		var hw_s: float = float(br.get("hw", L * 0.25))
		var side_z_s: float = (br["side"] as Vector3).z
		var zk_z_s: float = clampf((br["at"] as Vector3).z + float(br.get("zk", 0.0)) * side_z_s, cz_s - hw_s, cz_s + hw_s)
		for gz_s: float in [cz_s - hw_s, cz_s, zk_z_s, cz_s + hw_s]:
			var xs_s: float = _end_cap_break_x(br, gz_s, bx)
			if xs_s < x_lo:
				x_lo = xs_s
			if xs_s > x_hi:
				x_hi = xs_s
	var pad: float = L * 0.08
	x_lo -= pad
	x_hi += pad
	var faces := PackedVector3Array()
	for pc: Dictionary in pieces:
		if not is_same(abort, null) and abort.cancelled():
			return fallback
		for sd: Dictionary in pc["surfs"]:
			if not bool(sd.get("skin", false)):
				continue
			var arr: Array = sd["arrays"]
			if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nv: int = vs.size()
			var idx_v: Variant = arr[Mesh.ARRAY_INDEX]
			if idx_v is PackedInt32Array and not (idx_v as PackedInt32Array).is_empty():
				var idx: PackedInt32Array = idx_v
				for t: int in range(0, idx.size() - 2, 3):
					var ia: int = idx[t]
					var ib: int = idx[t + 1]
					var ic: int = idx[t + 2]
					if ia < 0 or ib < 0 or ic < 0 or ia >= nv or ib >= nv or ic >= nv:
						continue
					var a: Vector3 = vs[ia]
					var b: Vector3 = vs[ib]
					var c: Vector3 = vs[ic]
					if maxf(a.x, maxf(b.x, c.x)) < x_lo or minf(a.x, minf(b.x, c.x)) > x_hi:
						continue
					faces.append(a); faces.append(b); faces.append(c)
			else:
				for t: int in range(0, nv - 2, 3):
					var a: Vector3 = vs[t]
					var b: Vector3 = vs[t + 1]
					var c: Vector3 = vs[t + 2]
					if maxf(a.x, maxf(b.x, c.x)) < x_lo or minf(a.x, minf(b.x, c.x)) > x_hi:
						continue
					faces.append(a); faces.append(b); faces.append(c)
	return _section_trimesh(faces) if not faces.is_empty() else fallback


static func _breach_piece_end_caps(pc: Dictionary, specs: Array, L: float, abort: CutAbort) -> void:
	var surfs: Array = pc["surfs"]
	var drop_surfs := {}
	var any_changed := false
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[si]
		var is_skin: bool = bool(sd.get("skin", false))
		var is_liner: bool = bool(sd.get("room_finish", false)) and not sd.has("joint_face")
		if not is_skin and not is_liner:
			continue
		var res: Dictionary = _end_cap_carve_surface(sd["arrays"], specs, L, 0.85, abort)
		if bool(res["changed"]):
			any_changed = true
			var next_arr: Array = res["arr"]
			if next_arr.is_empty():
				drop_surfs[si] = true
			else:
				sd["arrays"] = next_arr
	if any_changed:
		if not drop_surfs.is_empty():
			var kept_surfs: Array = []
			for si: int in surfs.size():
				if not drop_surfs.has(si):
					kept_surfs.append(surfs[si])
			pc["surfs"] = kept_surfs
		var final_surfs: Array = pc["surfs"]
		var next_pts := PackedVector3Array()
		var total_n := 0
		for si_n: int in final_surfs.size():
			var vs_n: PackedVector3Array = final_surfs[si_n]["arrays"][Mesh.ARRAY_VERTEX]
			var nv_n: int = vs_n.size()
			total_n += nv_n
			var step_n: int = maxi(1, nv_n / 120)
			for vi_n: int in range(0, nv_n, step_n):
				if vs_n[vi_n].is_finite():
					next_pts.append(vs_n[vi_n])
		pc["n"] = total_n
		pc["pts"] = next_pts


static func _breach_internal_end_caps(pieces: Array, plan: Dictionary, envelope: TriangleMesh, abort: CutAbort, parallel := false, share_lanes := false) -> void:
	var breaks: Array = plan.get("breaks", [])
	if pieces.size() < 2 or breaks.is_empty():
		return
	var L: float = maxf(float(plan.get("L", 1.0)), 0.1)
	var n_main: int = mini(int(plan.get("n_main", pieces.size())), pieces.size())
	if n_main < 2:
		return
	# Collect skin X extents for every main piece before mutating any geometry.
	var skin_xlo := PackedFloat32Array()
	var skin_xhi := PackedFloat32Array()
	skin_xlo.resize(n_main); skin_xlo.fill(INF)
	skin_xhi.resize(n_main); skin_xhi.fill(-INF)
	for pi: int in n_main:
		if not is_same(abort, null) and abort.cancelled():
			return
		var pc_s: Dictionary = pieces[pi]
		for sd_s: Dictionary in pc_s["surfs"]:
			if not bool(sd_s.get("skin", false)):
				continue
			var vs_s: PackedVector3Array = sd_s["arrays"][Mesh.ARRAY_VERTEX]
			for v_s: Vector3 in vs_s:
				if v_s.is_finite():
					if v_s.x < skin_xlo[pi]: skin_xlo[pi] = v_s.x
					if v_s.x > skin_xhi[pi]: skin_xhi[pi] = v_s.x
	var specs_per_piece: Array = []
	for _i: int in n_main:
		specs_per_piece.append([])
	for bi: int in breaks.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		var bx: float = (br["at"] as Vector3).x
		var neg_pi := -1
		var neg_best := INF
		var pos_pi := -1
		var pos_best := INF
		for pi: int in n_main:
			if skin_xlo[pi] >= skin_xhi[pi]:
				continue
			var mid_x: float = (skin_xlo[pi] + skin_xhi[pi]) * 0.5
			if mid_x < bx and skin_xhi[pi] >= bx - L * 0.14 and skin_xlo[pi] < bx - L * 0.02:
				var gap_n: float = absf(skin_xhi[pi] - bx)
				if gap_n < neg_best:
					neg_best = gap_n
					neg_pi = pi
			elif mid_x > bx and skin_xlo[pi] <= bx + L * 0.14 and skin_xhi[pi] > bx + L * 0.02:
				var gap_p: float = absf(skin_xlo[pi] - bx)
				if gap_p < pos_best:
					pos_best = gap_p
					pos_pi = pi
		if neg_pi < 0 or pos_pi < 0 or neg_pi == pos_pi:
			continue
		var slab_tm: TriangleMesh = null
		var slab_built := false
		for side_pair: Array in [[neg_pi, pos_pi, -1.0], [pos_pi, neg_pi, 1.0]]:
			var pc_i: int = int(side_pair[0])
			var opp_i: int = int(side_pair[1])
			var inward_sign: float = float(side_pair[2])
			var pc: Dictionary = pieces[pc_i]
			var opp: Dictionary = pieces[opp_i]
			if bool(pc.get("frag", false)) or not pc.has("wreck_skin") or not _carries_rooms(pc):
				continue
			var skin_w: float = maxf(float(pc.get("wreck_skin", 0.0)), L * 0.005)
			# Gather pc's nearby room AABB and both pieces' nearby skin AABBs around br.
			var rm_ylo := INF; var rm_yhi := -INF
			var rm_zlo := INF; var rm_zhi := -INF
			var pc_sk_ylo := INF; var pc_sk_yhi := -INF
			var pc_sk_zlo := INF; var pc_sk_zhi := -INF
			var skew_cap_b: bool = not br.has("path") and bool(br.get("skew_end_cap", false)) and br.has("seam_x")
			var seam_x_b: float = float(br["seam_x"]) if skew_cap_b else bx
			for sd_p: Dictionary in pc["surfs"]:
				var is_sk_p: bool = bool(sd_p.get("skin", false))
				var is_rm_p: bool = bool(sd_p.get("interior", false)) and not bool(sd_p.get("room_finish", false)) and not sd_p.has("joint_face")
				if not is_sk_p and not is_rm_p:
					continue
				var vs_p: PackedVector3Array = sd_p["arrays"][Mesh.ARRAY_VERTEX]
				for v_p: Vector3 in vs_p:
					if not v_p.is_finite():
						continue
					var br_x_p: float = _end_cap_break_x(br, v_p.z, bx)
					var d_p: float = (v_p.x - br_x_p) * inward_sign
					var d_sp: float = (v_p.x - seam_x_b) * inward_sign if skew_cap_b else d_p
					if is_rm_p and ((d_p >= -L * 0.02 and d_p <= L * 0.09) or (skew_cap_b and d_sp >= -L * 0.02 and d_sp <= L * 0.09)):
						if v_p.y < rm_ylo: rm_ylo = v_p.y
						if v_p.y > rm_yhi: rm_yhi = v_p.y
						if v_p.z < rm_zlo: rm_zlo = v_p.z
						if v_p.z > rm_zhi: rm_zhi = v_p.z
					elif is_sk_p and ((d_sp >= L * 0.005 and ((d_p >= L * 0.005 and d_p <= L * 0.09) or d_sp <= L * 0.09)) if skew_cap_b else (d_p >= L * 0.005 and d_p <= L * 0.09)):
						if v_p.y < pc_sk_ylo: pc_sk_ylo = v_p.y
						if v_p.y > pc_sk_yhi: pc_sk_yhi = v_p.y
						if v_p.z < pc_sk_zlo: pc_sk_zlo = v_p.z
						if v_p.z > pc_sk_zhi: pc_sk_zhi = v_p.z
			if rm_ylo >= rm_yhi or rm_zlo >= rm_zhi or pc_sk_ylo >= pc_sk_yhi or pc_sk_zlo >= pc_sk_zhi:
				continue
			var opp_sk_ylo := INF; var opp_sk_yhi := -INF
			var opp_sk_zlo := INF; var opp_sk_zhi := -INF
			for sd_o: Dictionary in opp["surfs"]:
				if not bool(sd_o.get("skin", false)):
					continue
				var vs_o: PackedVector3Array = sd_o["arrays"][Mesh.ARRAY_VERTEX]
				for v_o: Vector3 in vs_o:
					if not v_o.is_finite():
						continue
					var br_x_o: float = _end_cap_break_x(br, v_o.z, bx)
					var d_o: float = (v_o.x - br_x_o) * (-inward_sign)
					var d_so: float = (v_o.x - seam_x_b) * (-inward_sign) if skew_cap_b else d_o
					if (d_so >= L * 0.005 and ((d_o >= L * 0.005 and d_o <= L * 0.09) or d_so <= L * 0.09)) if skew_cap_b else (d_o >= L * 0.005 and d_o <= L * 0.09):
						if v_o.y < opp_sk_ylo: opp_sk_ylo = v_o.y
						if v_o.y > opp_sk_yhi: opp_sk_yhi = v_o.y
						if v_o.z < opp_sk_zlo: opp_sk_zlo = v_o.z
						if v_o.z > opp_sk_zhi: opp_sk_zhi = v_o.z
			if opp_sk_ylo >= opp_sk_yhi or opp_sk_zlo >= opp_sk_zhi:
				continue
			var pad: float = skin_w * 0.5
			var y_lo: float = maxf(rm_ylo - pad, maxf(pc_sk_ylo, opp_sk_ylo) + skin_w)
			var y_hi: float = minf(rm_yhi + pad, minf(pc_sk_yhi, opp_sk_yhi) - skin_w)
			var z_lo: float = maxf(rm_zlo - pad, maxf(pc_sk_zlo, opp_sk_zlo) + skin_w)
			var z_hi: float = minf(rm_zhi + pad, minf(pc_sk_zhi, opp_sk_zhi) - skin_w)
			if y_hi - y_lo < skin_w * 1.2 or z_hi - z_lo < skin_w * 1.2:
				continue
			if not _end_cap_has_candidate(pc, br, bx, inward_sign, y_lo, y_hi, z_lo, z_hi, L):
				continue
			# Build a 2D clearance grid across the shared envelope cross-section on both sides of br
			# using a local break-slab TriangleMesh so non-convex features (U-canyons, twin-rail gaps,
			# beveled shoulders) stay intact at low raycast cost.
			var ny := 11
			var nz := 17
			var grid := PackedFloat32Array()
			if not is_same(envelope, null):
				if not slab_built:
					slab_tm = _end_cap_break_slab_tm(pieces, br, bx, L, envelope, abort)
					slab_built = true
				var ray_tm: TriangleMesh = slab_tm if not is_same(slab_tm, null) else envelope
				grid.resize(ny * nz)
				var pc_len: float = maxf(skin_xhi[pc_i] - skin_xlo[pc_i], L * 0.02)
				var opp_len: float = maxf(skin_xhi[opp_i] - skin_xlo[opp_i], L * 0.02)
				var off_pc: float = minf(L * 0.032, pc_len * 0.40)
				var off_opp: float = minf(L * 0.032, opp_len * 0.40)
				var req_clear: float = skin_w * 0.85
				var max_need: float = req_clear + skin_w * 1.15
				var out_val: float = -maxf(skin_w * 3.0, maxf((y_hi - y_lo) / float(ny - 1), (z_hi - z_lo) / float(nz - 1)))
				var any_buried := false
				for iy: int in ny:
					var gy: float = lerpf(y_lo, y_hi, float(iy) / float(ny - 1))
					for iz: int in nz:
						var gz: float = lerpf(z_lo, z_hi, float(iz) / float(nz - 1))
						var br_xz: float = _end_cap_break_x(br, gz, bx)
						var x_pc: float = br_xz + inward_sign * off_pc
						var x_opp: float = br_xz - inward_sign * off_opp
						if skew_cap_b:
							# Straddle both the skewed tear and the authored step seam so a diagonal tear crossing
							# into a wider block never puts both probes on the wider side and carves exterior shoulders.
							if inward_sign > 0.0:
								x_pc = maxf(br_xz, seam_x_b) + off_pc
								x_opp = minf(br_xz, seam_x_b) - off_opp
							else:
								x_pc = minf(br_xz, seam_x_b) - off_pc
								x_opp = maxf(br_xz, seam_x_b) + off_opp
						var q_pc := Vector3(x_pc, gy, gz)
						var q_opp := Vector3(x_opp, gy, gz)
						var c_pc: float = _end_cap_outer_clearance(ray_tm, q_pc, skin_w, max_need)
						var c_opp: float = _end_cap_outer_clearance(ray_tm, q_opp, skin_w, max_need) if c_pc >= 0.0 else -1.0
						var val: float = out_val
						if c_pc >= 0.0 and c_opp >= 0.0:
							val = minf(c_pc, c_opp) - req_clear
							if val > 0.0:
								any_buried = true
						grid[iy * nz + iz] = val
				if not any_buried:
					continue
			var jag_amp: float = minf(skin_w * 0.85, minf(y_hi - y_lo, z_hi - z_lo) * 0.12)
			var spec := {
				"br": br, "bx": bx, "inward_sign": inward_sign,
				"y_lo": y_lo, "y_hi": y_hi, "z_lo": z_lo, "z_hi": z_hi,
				"ny": ny, "nz": nz, "grid": grid,
				"jag_amp": jag_amp, "k_j": 16.0 / L, "phase": float(pc_i) * 2.13 + float(bi) * 1.37,
			}
			(specs_per_piece[pc_i] as Array).append(spec)
	var breach_pis := PackedInt32Array()
	for pi: int in n_main:
		if not (specs_per_piece[pi] as Array).is_empty():
			breach_pis.append(pi)
	if breach_pis.is_empty():
		return
	var breach_lanes := _reserve_cut_lanes(breach_pis.size(), share_lanes) if parallel and breach_pis.size() > 1 else 0
	if breach_lanes == 0:
		for bi_p: int in breach_pis.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var pi: int = breach_pis[bi_p]
			_breach_piece_end_caps(pieces[pi], specs_per_piece[pi], L, abort)
	else:
		_run_cut_batch(func(i: int) -> void:
			var pi: int = breach_pis[i]
			_breach_piece_end_caps(pieces[pi], specs_per_piece[pi], L, abort),
			breach_pis.size(), breach_lanes, "death cut end-cap breach")


# Apply jagged peel dorsal overhangs and blasted interior damage across Sunward _split_labels pieces (Bastion V17_37 & #3156).
static func _sunward_jagged_label_damage(pieces: Array, plan: Dictionary, L: float, abort: CutAbort) -> void:
	var breaks: Array = plan.get("breaks", [])
	if pieces.size() < 2 or breaks.is_empty():
		return
	var piece_peels: Array = []
	var shrank_pieces := {}
	for _i: int in pieces.size():
		piece_peels.append([])
	# Phase 1: Re-partition peeled dorsal armor skin into asymmetric jagged overhangs clinging to the main hull.
	var peel_joint_ids := {}
	for bi: int in breaks.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var br: Dictionary = breaks[bi]
		if not br.has("span") or not br.has("label_pairs"):
			continue
		var pairs: Array = br["label_pairs"]
		for pi_pair: int in pairs.size():
			var pair: Vector2i = pairs[pi_pair]
			var pa_i: int = pair.x
			var pb_i: int = pair.y
			if pa_i < 0 or pb_i < 0 or pa_i >= pieces.size() or pb_i >= pieces.size() or pa_i == pb_i:
				continue
			var n_a: int = int((pieces[pa_i] as Dictionary).get("n", 0))
			var n_b: int = int((pieces[pb_i] as Dictionary).get("n", 0))
			var base_pi: int = pa_i if n_a >= n_b else pb_i
			var cap_pi: int = pb_i if base_pi == pa_i else pa_i
			var base_pc: Dictionary = pieces[base_pi]
			var cap_pc: Dictionary = pieces[cap_pi]
			var peel: Dictionary = _sunward_peel_spec(base_pc, cap_pc, br, base_pi, cap_pi, L, abort)
			if peel.is_empty():
				continue
			peel_joint_ids[int(peel["joint_id"])] = true
			(piece_peels[base_pi] as Array).append(peel)
			var cap_surfs: Array = cap_pc["surfs"]
			var base_surfs: Array = base_pc["surfs"]
			var moved_any := false
			for si: int in cap_surfs.size():
				if not is_same(abort, null) and abort.cancelled():
					return
				var sd: Dictionary = cap_surfs[si]
				if not bool(sd.get("skin", false)):
					continue
				var sd_skin_arr: Array = sd["arrays"]
				var split_res: Dictionary = _sunward_peel_transfer_skin(sd_skin_arr, peel, L, abort)
				if split_res.is_empty():
					continue
				var base_idx: PackedInt32Array = split_res["base_idx"]
				var cap_idx: PackedInt32Array = split_res["cap_idx"]
				# Keep both pieces carrying real skin geometry.
				if base_idx.size() < 9 or cap_idx.size() < 24:
					continue
				var full_arr: Array = split_res["arr"]
				sd["arrays"] = _sunward_compact_raw(full_arr, cap_idx)
				var overhang_sd: Dictionary = sd.duplicate()
				overhang_sd["arrays"] = _sunward_compact_raw(full_arr, base_idx)
				base_surfs.append(overhang_sd)
				moved_any = true
			if moved_any:
				shrank_pieces[cap_pi] = true
				_sunward_curl_peel_rim(base_pc, peel, false, L, abort)
				_sunward_curl_peel_rim(cap_pc, peel, true, L, abort)
			# Always hollow out central peel joint_face tarps on Sunward pieces even when cap skin didn't transfer.
			_sunward_jagged_joint_face(base_pc, peel, L)
			_sunward_jagged_joint_face(cap_pc, peel, L)
	# Phase 2: Hollow transverse joint_faces covering authored rooms, clear open-bay inner liner ceilings,
	# blast-carve exposed upper decks/room lids, snap selected exposed ribs, and buckle/tilt torn girders.
	for pi: int in pieces.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var pc: Dictionary = pieces[pi]
		var peels: Array = piece_peels[pi]
		var shrank: bool = shrank_pieces.has(pi)
		var surfs: Array = pc["surfs"]
		var has_interior := false
		for si_chk: int in surfs.size():
			var sd_chk: Dictionary = surfs[si_chk]
			if bool(sd_chk.get("interior", false)) and not sd_chk.has("joint_face"):
				has_interior = true
				break
		if has_interior:
			# Hollow out any non-peel transverse joint_face sheets covering real authored interior rooms.
			var jf_rim_base: float = maxf(float(pc.get("wreck_skin", 0.011 * L)) * 1.35, L * 0.014)
			var drop_tjf := {}
			for si_jf: int in surfs.size():
				var sd_jf: Dictionary = surfs[si_jf]
				if not sd_jf.has("joint_face") or peel_joint_ids.has(int(sd_jf.get("joint", -1))):
					continue
				var jarr: Array = sd_jf["arrays"]
				if jarr.size() <= Mesh.ARRAY_INDEX or not (jarr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (jarr[Mesh.ARRAY_INDEX] is PackedInt32Array):
					continue
				var jvs: PackedVector3Array = jarr[Mesh.ARRAY_VERTEX]
				var jidx: PackedInt32Array = jarr[Mesh.ARRAY_INDEX]
				var y_lo: float = INF; var y_hi: float = -INF
				var z_lo: float = INF; var z_hi: float = -INF
				for jv: Vector3 in jvs:
					if jv.is_finite():
						y_lo = minf(y_lo, jv.y); y_hi = maxf(y_hi, jv.y)
						z_lo = minf(z_lo, jv.z); z_hi = maxf(z_hi, jv.z)
				var hy_j: float = (y_hi - y_lo) * 0.5
				var hz_j: float = (z_hi - z_lo) * 0.5
				if hy_j <= 0.12 or hz_j <= 0.12:
					continue
				var cy_j: float = (y_lo + y_hi) * 0.5
				var cz_j: float = (z_lo + z_hi) * 0.5
				var rim_y: float = minf(jf_rim_base, hy_j * 0.38)
				var rim_z: float = minf(jf_rim_base, hz_j * 0.38)
				var iy_j: float = maxf(hy_j - rim_y, 1e-4)
				var iz_j: float = maxf(hz_j - rim_z, 1e-4)
				var jcol_raw: Variant = jarr[Mesh.ARRAY_COLOR]
				var jcols := PackedColorArray()
				if jcol_raw is PackedColorArray and (jcol_raw as PackedColorArray).size() == jvs.size():
					jcols = jcol_raw
				var jkept := PackedInt32Array()
				var jdropped := false
				for jt: int in range(0, jidx.size() - 2, 3):
					var ja: int = jidx[jt]; var jb: int = jidx[jt + 1]; var jc: int = jidx[jt + 2]
					if not _sunward_valid_tri(jvs, ja, jb, jc):
						jdropped = true
						continue
					var jcen: Vector3 = (jvs[ja] + jvs[jb] + jvs[jc]) / 3.0
					var dy_e: float = (jcen.y - cy_j) / iy_j
					var dz_e: float = (jcen.z - cz_j) / iz_j
					var rim_tag: bool = not jcols.is_empty() and (jcols[ja].g > 0.75 or jcols[jb].g > 0.75 or jcols[jc].g > 0.75)
					if dy_e * dy_e + dz_e * dz_e < 1.0 and (not rim_tag or dy_e * dy_e + dz_e * dz_e < 0.55):
						jdropped = true
						continue
					jkept.append(ja); jkept.append(jb); jkept.append(jc)
				if jdropped:
					if jkept.is_empty():
						drop_tjf[si_jf] = true
					else:
						sd_jf["arrays"] = _sunward_compact_raw(jarr, jkept)
			if not drop_tjf.is_empty():
				var cleaned_surfs: Array = []
				for si_c: int in surfs.size():
					if not drop_tjf.has(si_c):
						cleaned_surfs.append(surfs[si_c])
				pc["surfs"] = cleaned_surfs
				surfs = cleaned_surfs
			var slices: Dictionary = _open_bay_hull_slices(pc, abort)
			if not slices.is_empty():
				var hbox: AABB = slices["box"]
				var hbox_grow: AABB = hbox.grow(L * 0.005)
				# Build TriangleMesh only for shrunken cap pieces (tiny skin) so we never spend seconds building
				# a full battleship BVH on the cut worker; base hull bends are bounded strictly by hbox and slices.
				var piece_tm: TriangleMesh = null
				if shrank:
					var pfaces := PackedVector3Array()
					for si: int in surfs.size():
						var sd_f: Dictionary = surfs[si]
						if bool(sd_f.get("skin", false)) or sd_f.has("joint_face"):
							_section_faces(sd_f, pfaces, abort)
					piece_tm = _section_trimesh(pfaces)
				var piece_tol: float = L * 0.012
				var in_sis := PackedInt32Array()
				var live_verts: Array = []
				var live_tris: Array = []
				var remove_surfs := {}
				for si: int in surfs.size():
					if not is_same(abort, null) and abort.cancelled():
						return
					var sd: Dictionary = surfs[si]
					if not bool(sd.get("interior", false)) or sd.has("joint_face"):
						continue
					var is_liner_lbl: bool = bool(sd.get("room_finish", false))
					if is_liner_lbl and not peels.is_empty():
						# Clear untextured _inside_skin ceiling triangles inside open dorsal peel bays so they never
						# hang under the peeled roof as a flat muddy blanket.
						var larr: Array = sd["arrays"]
						if larr.size() > Mesh.ARRAY_INDEX and larr[Mesh.ARRAY_VERTEX] is PackedVector3Array and larr[Mesh.ARRAY_INDEX] is PackedInt32Array:
							var lvs: PackedVector3Array = larr[Mesh.ARRAY_VERTEX]
							var lidx: PackedInt32Array = larr[Mesh.ARRAY_INDEX]
							var lkept := PackedInt32Array()
							var ldropped := false
							for lt: int in range(0, lidx.size() - 2, 3):
								var la: int = lidx[lt]; var lb: int = lidx[lt + 1]; var lc: int = lidx[lt + 2]
								if not _sunward_valid_tri(lvs, la, lb, lc):
									ldropped = true
									continue
								var lcen: Vector3 = (lvs[la] + lvs[lb] + lvs[lc]) / 3.0
								var in_peel_ceil := false
								for lpi: int in peels.size():
									var lpeel: Dictionary = peels[lpi]
									var lx0: float = float(lpeel["x0"]) - L * 0.02
									var lx1: float = float(lpeel["x1"]) + L * 0.02
									if lcen.x >= lx0 and lcen.x <= lx1:
										var lat: Vector3 = lpeel["at"]
										var lin_dir: Vector3 = lpeel["n_in"]
										var linto: float = (lcen - lat).dot(lin_dir)
										var lbay: float = maxf(float(lpeel["bay_depth"]), L * 0.04)
										if linto < lbay * 0.42:
											in_peel_ceil = true
											break
								if in_peel_ceil:
									ldropped = true
								else:
									lkept.append(la); lkept.append(lb); lkept.append(lc)
							if ldropped:
								sd["arrays"] = _sunward_compact_raw(larr, lkept)
					elif not bool(sd.get("fixture_lens", false)):
						var sd_arr_in: Array = sd["arrays"]
						sd["arrays"] = _sunward_carve_interior_surface(sd_arr_in, plan, peels, hbox, L, false, abort)
					var arr: Array = sd["arrays"]
					var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
					var kept := PackedInt32Array()
					if shrank and not is_same(piece_tm, null):
						# Only ray-filter unmoved interior vertices on pieces whose outer skin shrank (the detached roof cap).
						# Cache enclosure per vertex index to avoid repeated raycasts on shared vertices.
						var v_ok := PackedByteArray()
						v_ok.resize(vs.size())
						v_ok.fill(0)
						for t: int in range(0, idx.size() - 2, 3):
							var ia: int = idx[t]
							var ib: int = idx[t + 1]
							var ic: int = idx[t + 2]
							if not _sunward_valid_tri(vs, ia, ib, ic):
								continue
							var tri_ok := true
							for vi_c: int in [ia, ib, ic]:
								var st_v: int = v_ok[vi_c]
								if st_v == 0:
									var pv_c: Vector3 = vs[vi_c]
									var ok_c: bool = hbox_grow.has_point(pv_c) and _open_bay_point_enclosed(piece_tm, pv_c, piece_tol)
									v_ok[vi_c] = 1 if ok_c else 2
									st_v = v_ok[vi_c]
								if st_v != 1:
									tri_ok = false
									break
							if tri_ok:
								kept.append(ia); kept.append(ib); kept.append(ic)
					else:
						kept = idx
					if kept.is_empty():
						remove_surfs[si] = true
					else:
						in_sis.append(si)
						live_verts.append(vs)
						live_tris.append(kept)
				if not in_sis.is_empty():
					var solved: Dictionary = _open_bay_solve_bends(live_verts, live_tris, plan, hbox, slices, piece_tm, L, abort, peels)
					if not is_same(abort, null) and abort.cancelled():
						return
					var bend_bwids: Array = solved.get("bwid", [])
					var bend_orig: PackedVector3Array = solved.get("orig", PackedVector3Array())
					var bend_pos: PackedVector3Array = solved.get("pos", PackedVector3Array())
					var surf_moved: PackedByteArray = solved.get("surf_moved", PackedByteArray())
					for li: int in in_sis.size():
						var si: int = in_sis[li]
						var sd: Dictionary = surfs[si]
						var kept_li: PackedInt32Array = live_tris[li]
						var moved_li: bool = li < surf_moved.size() and surf_moved[li] != 0
						if not shrank and not moved_li:
							continue
						var bwid_li: PackedInt32Array = bend_bwids[li] if li < bend_bwids.size() else PackedInt32Array()
						var shift_uv: bool = not bool(sd.get("fixture_lens", false))
						var sd_arr_c: Array = sd["arrays"]
						sd["arrays"] = _open_bay_compact_surface(sd_arr_c, kept_li, plan, hbox, slices, piece_tm, L, moved_li, shift_uv, bwid_li, bend_orig, bend_pos)
				if not remove_surfs.is_empty():
					var next_surfs: Array = []
					for si: int in surfs.size():
						if not remove_surfs.has(si):
							next_surfs.append(surfs[si])
					pc["surfs"] = next_surfs
		# Refresh piece vertex count and sample cloud after jagged peel transfer and blast carving.
		var final_surfs: Array = pc["surfs"]
		var next_pts := PackedVector3Array()
		var total_n := 0
		for si_n: int in final_surfs.size():
			var sd_n: Dictionary = final_surfs[si_n]
			var arr_n: Array = sd_n["arrays"]
			var vs_n: PackedVector3Array = arr_n[Mesh.ARRAY_VERTEX]
			var nv_n: int = vs_n.size()
			total_n += nv_n
			var step_n: int = maxi(1, nv_n / 120)
			for vi_n: int in range(0, nv_n, step_n):
				if vs_n[vi_n].is_finite():
					next_pts.append(vs_n[vi_n])
		pc["n"] = total_n
		pc["pts"] = next_pts



# Trace the actual welded boundary loops. Ear clipping uses boundary vertices only:
# no centre vertex, radial bands or centre-point ribs can show through as spokes.
static func _seal_piece(pc: Dictionary, abort: CutAbort = null, envelope: TriangleMesh = null) -> void:
	_seal_edges(pc, abort)
	_seal_loops(pc, abort, envelope)


# The seal's first half: weld the piece and find its boundary edges. pc["_seal"] holds them for _seal_loops; its "ends"
# give each boundary edge's end positions (on one grid, lower first, as an AABB) for the cut's count of pieces per edge.
static func _seal_edges(pc: Dictionary, abort: CutAbort = null) -> void:
	pc.erase("_seal")
	var all_edges := {}
	var welds := {}
	var skin_points := {}
	var positions := PackedVector3Array()
	var bounds := AABB()
	var first := true
	var surfs: Array = pc["surfs"]
	for sd: Dictionary in surfs:
		var arr: Array = sd["arrays"]
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for i in verts.size():
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
			var p := verts[i]
			if not p.is_finite(): continue
			if first:
				bounds = AABB(p, Vector3.ZERO)
				first = false
			else: bounds = bounds.expand(p)
	if first: return
	pc["section_scale"] = bounds.size.length()
	var quantum := maxf(bounds.size.length() * 0.000001, 0.000001)
	for si in surfs.size():
		var sd: Dictionary = surfs[si]
		# The actual hull skin supplies the tear outlines. Authored insides keep their own thickness and paint.
		if bool(pc.get("authored", false)) and bool(sd.get("interior", false)): continue
		var arr: Array = sd["arrays"]
		var pts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var ids := PackedInt32Array()
		ids.resize(pts.size())
		ids.fill(-1)
		for i in pts.size():
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
			if not pts[i].is_finite(): continue
			var key := Vector3i((pts[i] / quantum).round())
			if not welds.has(key):
				welds[key] = positions.size()
				positions.append(pts[i])
			ids[i] = int(welds[key])
			if bool(sd.get("skin", false)): skin_points[ids[i]] = true
		for t in range(0, idx.size() - 2, 3):
			if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
			for j in 3:
				var ka := ids[idx[t + j]]
				var kb := ids[idx[t + (j + 1) % 3]]
				if ka < 0 or kb < 0 or ka == kb: continue
				var key := Vector2i(mini(ka, kb), maxi(ka, kb))
				if all_edges.has(key): all_edges.erase(key)
				else: all_edges[key] = Vector3i(si, idx[t + j], idx[t + (j + 1) % 3])
	pc["boundary_edges"] = all_edges.size()
	# the ends on one grid for every piece (a millionth of the ship's length), so both sides of a tear name an edge alike
	var grid := maxf(float(pc.get("L", 1.0)) * 0.000001, 0.000001)
	var ends := {}
	for key: Vector2i in all_edges:
		var e: Vector3i = all_edges[key]
		var s_sd: Dictionary = surfs[e.x]
		var s_arr: Array = s_sd["arrays"]
		var spts: PackedVector3Array = s_arr[Mesh.ARRAY_VERTEX]
		var a := (spts[e.y] / grid).round()
		var b := (spts[e.z] / grid).round()
		ends[key] = AABB(a, b) if a < b else AABB(b, a)
	pc["_seal"] = {"edges": all_edges, "ends": ends, "positions": positions, "skin_points": skin_points, "bounds": bounds, "quantum": quantum}


# The seal's second half: walk the boundary loops and cap them. sides (from _cut) counts the pieces each boundary edge
# borders; with it, a loop whose every edge borders only this piece is a rim the source already had, left open (issue
# 2425). Without it (a piece sealed on its own) every loop is capped, as before.
static func _seal_loops(pc: Dictionary, abort: CutAbort = null, envelope: TriangleMesh = null, sides: Variant = null) -> void:
	var seal: Dictionary = pc.get("_seal", {})
	pc.erase("_seal")
	if seal.is_empty(): return
	var all_edges: Dictionary = seal["edges"]
	var ends: Dictionary = seal["ends"]
	var positions: PackedVector3Array = seal["positions"]
	var skin_points: Dictionary = seal["skin_points"]
	var bounds: AABB = seal["bounds"]
	var quantum: float = seal["quantum"]
	var shared: Dictionary = sides if sides is Dictionary else {}
	var adj := {}
	var edge_count := 0
	for key: Vector2i in all_edges:
		if (edge_count & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		edge_count += 1
		for j in 2:
			var node_k: int = key[j]
			var other_k: int = key[1 - j]
			var list: Array[int]
			if adj.has(node_k):
				list = adj[node_k]
			else:
				list = []
				adj[node_k] = list
			list.append(other_k)
	var remaining := all_edges.duplicate()
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray(), "envelope": envelope}
	pc["cap_loops"] = 0
	pc["cap_fallbacks"] = 0
	pc["rim_loops"] = 0
	var walked := 0
	for start: int in adj:
		if not is_same(abort, null) and abort.cancelled(): return
		var walk: Array[int] = [start]
		while not walk.is_empty():
			if (walked & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
			walked += 1
			var at: int = walk.back()
			var next := -1
			var neighbors: Array[int] = adj[at]
			for other: int in neighbors:
				var edge := Vector2i(mini(at, other), maxi(at, other))
				if remaining.has(edge):
					remaining.erase(edge)
					next = other
					break
			if next < 0:
				walk.pop_back()
				continue
			var seen := walk.find(next)
			if seen >= 0:
				var outline := PackedVector3Array()
				var skin_count := 0
				var torn := shared.is_empty()
				for j in range(seen, walk.size()):
					outline.append(positions[walk[j]])
					if skin_points.has(walk[j]): skin_count += 1
					if not torn:
						var nb: int = walk[j + 1] if j + 1 < walk.size() else next
						torn = int(shared.get(ends[Vector2i(mini(walk[j], nb), maxi(walk[j], nb))], 0)) >= 2
				if outline.size() >= 3 and not torn:
					pc["rim_loops"] = int(pc["rim_loops"]) + 1
				elif outline.size() >= 3:
					var hull_opening := skin_points.is_empty() or skin_count * 4 >= outline.size() * 3
					_cap_outline(cap, outline, bounds, quantum, pc, hull_opening, abort)
				walk.resize(seen + 1)
			else: walk.append(next)
	if int(pc.get("cap_kind", CAP_METAL)) == CAP_FLESH and bool(pc.get("authored", false)) and not is_same(envelope, null):
		_section_trim_flesh(cap, envelope, float(pc.get("L", 1.0)), abort)
	if not (cap["v"] as PackedVector3Array).is_empty():
		# The cut already split the authored rooms. Fitting a seal must not cut them again.
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = cap["v"]
		arr[Mesh.ARRAY_NORMAL] = cap["n"]
		arr[Mesh.ARRAY_COLOR] = cap["c"]
		_section_cap_charts(arr, float(pc.get("cut_uv_scale", _section_texel_scale(float(pc.get("L", 1.0))))), abort, pc.has("wreck_skin"))
		if not is_same(abort, null) and abort.cancelled(): return
		pc["cap"] = arr


static func _cap_outline(cap: Dictionary, outline: PackedVector3Array, bounds: AABB, quantum: float,
		pc: Dictionary, hull_opening := true, abort: CutAbort = null) -> void:
	if not is_same(abort, null) and abort.cancelled(): return
	var kind := int(pc.get("cap_kind", CAP_METAL))
	var authored := bool(pc.get("authored", false))
	# Only the hull opening gets a fitted flesh seal. Leave the cut on attached
	# organs and pore detail to their authored surfaces, without a second rim.
	if kind == CAP_FLESH and authored and not hull_opening: return
	var centre := Vector3.ZERO
	for p in outline: centre += p
	centre /= float(outline.size())
	var normal := Vector3.ZERO
	var radius := 0.0
	for i in outline.size():
		normal += (outline[i] - centre).cross(outline[(i + 1) % outline.size()] - centre)
		radius = maxf(radius, outline[i].distance_to(centre))
	if normal.length_squared() < 1e-16:
		for i in range(1, outline.size() - 1):
			var n := (outline[i] - outline[0]).cross(outline[i + 1] - outline[0])
			if n.length_squared() > normal.length_squared(): normal = n
	if normal.length_squared() < 1e-20: return
	normal = normal.normalized()
	var inward := normal if normal.dot(bounds.get_center() - centre) >= 0.0 else -normal
	var x := normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
	var y := x.cross(normal)
	var polygon := PackedVector2Array()
	var inset := PackedVector3Array()
	var depth := minf(radius * 0.075, bounds.size.length() * 0.035)
	var pc_plan: Dictionary = pc.get("plan", {})
	var torn := hull_opening and _loop_torn(pc_plan, outline)
	# INT-SUN ships with actual decks and open room shells behind this lip.
	# Sealing that volume across the mouth would hide the authored interior.
	# Issue 2966 r11 (Neon look r10: smooth untextured slabs on the thrown fragments): a fragment that carries the
	# ship's authored rooms opens on them like a main piece, instead of a flat backing seal across its torn face.
	# Issue 2966 r12 (Neon look r11, FIX FIRST 4: a thrown armour fragment with no rooms still sealed its torn face with
	# one flat untextured slab, the 0.9 backing). A metal fragment of an open-bay ship is a torn shell of the same plate:
	# it opens too, with the forged lip's real skin thickness, and its inside reads as the back of that plate (the wreck
	# shader's forged iron), never a flat seal across it.
	var open_bay := torn and authored and pc.has("wreck_skin") and (not bool(pc.get("frag", false)) or _carries_rooms(pc) or kind == CAP_METAL)
	if open_bay: depth = minf(float(pc["wreck_skin"]), radius * 0.35)
	# Issue 2966 r6 (Neon on the r5 pilot: black triangles fighting across the bow plate): on a cut across the hull the
	# lip ran from the skin straight along the cut normal, which lies in the skin's own plane, so the lip band sat on the
	# plating and the two fought for depth and shadow. On an export with an authored skin thickness the inner edge also
	# steps that thickness in from the skin, so the band crosses the plate's real cut thickness and leaves the skin plane.
	var skin_step := float(pc["wreck_skin"]) if pc.has("wreck_skin") and kind == CAP_METAL else 0.0
	for p in outline:
		polygon.append(Vector2((p - centre).dot(x), (p - centre).dot(y)))
		# Keep the outside welded to the skin. Bend the inside of the broken edge, not the whole section.
		var rough := sin(p.dot(Vector3(3.1, 5.7, 2.3))) * sin(p.dot(Vector3(8.3, 2.1, 4.7)))
		var bend := 0.42 if torn and kind == CAP_METAL else 0.12
		var step := Vector3.ZERO
		if skin_step > 0.0:
			var radial := (centre - p) - inward * (centre - p).dot(inward)
			if radial.length_squared() > 1e-12: step = radial.normalized() * minf(skin_step, radial.length() * 0.5)
		inset.append(p + (centre - p) * 0.018 + step + inward * depth * (1.0 + rough * bend))
	var indices := Geometry2D.triangulate_polygon(polygon)
	if not is_same(abort, null) and abort.cancelled(): return
	if indices.is_empty():
		# Imported non-planar/self-overlapping loops can fail 2D ear clipping.
		# A boundary-only zipper still seals them without a hub or radial spokes.
		pc["cap_fallbacks"] = int(pc["cap_fallbacks"]) + 1
		var lo := 0
		var hi := outline.size() - 1
		while hi - lo > 1:
			indices.append_array(PackedInt32Array([lo, lo + 1, hi]))
			lo += 1
			if hi - lo > 1:
				indices.append_array(PackedInt32Array([lo, hi - 1, hi]))
				hi -= 1
	var kit := false
	if not open_bay and (authored or kind != CAP_FLESH) and torn and not bool(pc.get("frag", false)) and pc.has("surfs"):
		kit = _section_kit(cap, pc, outline, inset, indices, polygon, centre, x, y, inward, depth, bounds, quantum, abort)
	if kind == CAP_FLESH and not kit and not is_same(cap.get("envelope"), null):
		# A sliver may not fit the section kit. Even its shallow seal must hug the cut.
		var fit := SectionFit.new()
		fit.envelope = cap["envelope"]
		fit.x = x
		fit.y = y
		for i in inset.size():
			if (i & 63) == 0 and not is_same(abort, null) and abort.cancelled(): return
			inset[i] = _inside_rim(fit, outline[i], inset[i])
	if not open_bay and not kit and (torn or not authored):
		# Legacy shells are sealed at the lip. It also closes slivers that cannot fit any interior relief.
		for i in range(0, indices.size(), 3):
			_cap_tri(cap, inset[indices[i]], inset[indices[i + 1]], inset[indices[i + 2]], Color(0.9, 0, 0, 1))
	if not authored and kind == CAP_FLESH and torn and not bool(pc.get("frag", false)) and pc.has("surfs"):
		_section_kit(cap, pc, outline, inset, indices, polygon, centre, x, y, inward, depth, bounds, quantum, abort)
	var edge_col := CAP_LIP if torn and kind != CAP_FLESH else CAP_LIP_INSET
	if open_bay and skin_step > 0.0:
		_forged_lip(cap, outline, centre, inward, depth, skin_step)
	else:
		for i in outline.size():
			var j := (i + 1) % outline.size()
			_cap_tri(cap, outline[i], outline[j], inset[j], edge_col, edge_col, CAP_LIP_INSET)
			_cap_tri(cap, outline[i], inset[j], inset[i], edge_col, CAP_LIP_INSET, CAP_LIP_INSET)
	# Only new tears get bent plates or fire sites, not existing kit openings.
	var ragged := torn and bool(pc.get("ragged", false))
	if ragged:
		# issue 484: the real torn rim, for the flash and fire sites (the cap also holds petals and long ribs that stick
		# out past the hull, and a site there floats beside the wreck)
		var lip: PackedVector3Array = pc.get("lip", PackedVector3Array())
		var lip_faction := str(pc.get("faction", ""))
		var outer_lip := lip_faction == "sunward" or lip_faction == "glasswrights" or lip_faction == "meridian"
		for i in range(0, outline.size(), maxi(1, outline.size() / 48)):
			if lip.size() < 512: lip.append(outline[i] if outer_lip else inset[i])
		pc["lip"] = lip
	# Issue 484: a torn rim, not a clean outline: peel dark plates or skin outward from the real break.
	# Issue 4122: a small open-bay Glasswright rim breaks in flat shards (no plate thickness); its big hulls keep their
	# cut panes, with none added.
	var small_rim := bool(pc.get("small_open_bay", false))
	if ragged and (kind == CAP_METAL or (kind == CAP_GLASS and small_rim)) and outline.size() >= 6 and radius > bounds.size.length() * 0.05:
		# Issue 2966 r6 / 4103: forged petals are torn plate with the skin's real thickness, not paper. Issue 4122: every
		# small open-bay metal rim is.
		var thick := 0.0
		if kind == CAP_METAL and (small_rim or bool(BREAKUP.of(String(pc.get("faction", "")))["forged"])):
			thick = float(pc.get("wreck_skin", depth * 0.3))
		_cap_petals(cap, outline, centre, inward, radius, quantum, bounds.size.length(), thick, small_rim)
	pc["cap_loops"] = int(pc["cap_loops"]) + 1


static func _carries_rooms(pc: Dictionary) -> bool:
	var surfs: Array = pc.get("surfs", [])
	for sd: Dictionary in surfs:
		if bool(sd.get("interior", false)):
			var arr: Array = sd["arrays"]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if not verts.is_empty():
				return true
	return false


const LIP_MID := Color(0.25, 0.62, 0, 1)   # issue 2966 r11: the forged lip's crease ring, between CAP_LIP and the inset


# Issue 2966 r11 (Neon looks r9 and r10: a smooth pale fold on the fore lower rim, a repeating sawtooth strip under it).
# Traced on the cloud replay of the pilot row: both were the torn lip band of an open-bay piece. Its outline runs in
# segments up to a unit long on the flat hull bottom, so each quad of the band was one flat facet as wide as the skin
# (0.19 here) plus its step, lit as a pale wedge, and its inset wobble came from sines of position, periodic along a
# straight cut, so it repeated as even teeth. The forged lip is the cut skin's real thickness bent once: the rim is
# split into short lengths (about half the skin), the band bends at a crease part way across the plate, and the depth,
# step and crease wander slowly along the rim by hashed value noise (no period), so light breaks across worked iron.
static func _forged_lip(cap: Dictionary, outline: PackedVector3Array, centre: Vector3, inward: Vector3, depth: float,
		skin: float) -> void:
	var seg := maxf(skin * 0.5, 0.0005)
	var outer := PackedVector3Array()
	var along := PackedFloat32Array()
	var run := 0.0
	var m := outline.size()
	for i in m:
		var a := outline[i]
		var b := outline[(i + 1) % m]
		var parts := clampi(ceili(a.distance_to(b) / seg), 1, 64)
		for k in parts:
			outer.append(a.lerp(b, float(k) / float(parts)))
			along.append(run + a.distance_to(b) * float(k) / float(parts))
		run += a.distance_to(b)
	var wave := maxf(skin * 2.5, seg * 3.0)   # the length over which the tear wanders
	var seed := _rand01(centre, 40.0) * 97.0
	# The torn outline zigzags at its own vertex spacing (Neon look r10: a sawtooth lower rim); the lip's crease and
	# inner edge follow a running mean of it over about one skin, so the plate's bend runs smooth and only its outer
	# edge keeps the hull's torn line.
	var n0 := outer.size()
	var win := clampi(int(round(skin / seg)), 1, 8)
	var smooth := PackedVector3Array()
	for i in n0:
		var acc := Vector3.ZERO
		for k in range(-win, win + 1):
			acc += outer[(i + k + n0) % n0]
		smooth.append(acc / float(2 * win + 1))
	var mid := PackedVector3Array()
	var inner := PackedVector3Array()
	for i in outer.size():
		var p := smooth[i]
		var u := along[i] / wave
		var radial := (centre - p) - inward * (centre - p).dot(inward)
		var rl := radial.length()
		var rdir := radial / rl if rl > 1e-6 else Vector3.ZERO
		var step := minf(skin, rl * 0.5)
		var d := depth * lerpf(0.75, 1.3, _wander(u, seed + 1.0))
		var q := p + (centre - p) * 0.018 + rdir * step * lerpf(0.7, 1.15, _wander(u, seed + 2.0)) + inward * d
		inner.append(q)
		# The crease: the plate bends part way across its cut, its middle standing a little out of the face.
		var c := p.lerp(q, lerpf(0.35, 0.6, _wander(u, seed + 3.0)))
		mid.append(c - inward * d * lerpf(0.06, 0.22, _wander(u, seed + 4.0)) - rdir * step * lerpf(0.0, 0.18, _wander(u, seed + 5.0)))
	var n := outer.size()
	for i in n:
		var j := (i + 1) % n
		_cap_tri(cap, outer[i], outer[j], mid[j], CAP_LIP, CAP_LIP, LIP_MID)
		_cap_tri(cap, outer[i], mid[j], mid[i], CAP_LIP, LIP_MID, LIP_MID)
		_cap_tri(cap, mid[i], mid[j], inner[j], LIP_MID, LIP_MID, CAP_LIP_INSET)
		_cap_tri(cap, mid[i], inner[j], inner[i], LIP_MID, CAP_LIP_INSET, CAP_LIP_INSET)


# Smooth hashed value noise along a rim (0..1): a new value each unit of u, eased between, never periodic.
static func _wander(u: float, k: float) -> float:
	var i := floorf(u)
	var f := u - i
	f = f * f * (3.0 - 2.0 * f)
	return lerpf(_rand01(Vector3(i, k, 0.0), k), _rand01(Vector3(i + 1.0, k, 0.0), k), f)


# True when a cap loop lies on the fracture plan's breaks or bite (a quarter of its points or more); with no plan
# (a Chorus rupture) every loop is a tear.
static func _loop_torn(plan: Dictionary, outline: PackedVector3Array) -> bool:
	if plan.is_empty(): return true
	var L: float = float(plan.get("L", 1.0))
	var bite: Dictionary = plan["bite"]
	var hits := 0
	var tried := 0
	var breaks: Array = plan["breaks"]
	for i in range(0, outline.size(), maxi(1, outline.size() / 16)):
		var q := outline[i]
		tried += 1
		var on := false
		for b: Dictionary in breaks:
			if absf(_break_f(b, q)) < L * 0.06: on = true
		if not on and not bite.is_empty():
			var bite_c: Vector3 = bite["c"]
			var d: Vector3 = q - bite_c
			on = Vector2(d.x / float(bite["rx"]), Vector2(d.y, d.z).length() / float(bite["ry"])).length_squared() < 2.2
		if on: hits += 1
	return hits * 4 >= tried


# A repeatable 0..1 value for a point (the same hull breaks the same way in a replay).
static func _rand01(p: Vector3, k: float) -> float:
	return fposmod(sin(p.dot(Vector3(12.9898, 78.233, 37.719)) + k * 17.31) * 43758.5453, 1.0)


# Bent plates peeled out from the torn rim: each spans a stretch of the outline, leans out of the face and away from
# its middle, and ends in a torn tooth. The peeled plates stay dark, leaving the heat on the welded edge.
static func _cap_petals(cap: Dictionary, outline: PackedVector3Array, centre: Vector3, inward: Vector3, radius: float, quantum: float, span_len: float, thick := 0.0, small_open_bay := false) -> void:
	var m := outline.size()
	var step := maxi(1, m / 26)
	var i := 0
	var made := 0
	var reach_span: float = 0.045 if small_open_bay else 0.025
	# Issue 4103: H7_23 (L=10.26) main-rim petals measure 0.83..2.85 px at cam 170 (5.4..18.6 px at cam 26).
	# A 0.80 px cutoff keeps all prominent main-rim petals while pruning ~98% of sub-pixel sub-loop shards.
	var min_reach: float = STAGING_UNITS_PER_PIXEL * (0.80 if small_open_bay else 1.5)
	while i < m and made < 28:
		# Issue 2966 r11 (Neon looks r9 and r10: a repeating sawtooth strip on the lower rim): a forged Sunward rim peels
		# in fewer, uneven plates of one to four steps with bare runs between, not a petal every step or two.
		var span := step * (1 + int(_rand01(outline[i], 1.0) * (4.0 if thick > 0.0 else 2.0)))
		var j := (i + span) % m
		var a := outline[i]
		var b := outline[j]
		# Issue 2966 r12 (Neon look r11: the fore lower rim still a ribbon of even pale teeth, six like spikes on the aft
		# ridge): a forged rim peels a plate here and there, a quarter of the stretches, not a fringe.
		if a.distance_to(b) > quantum * 3.0 and _rand01(a, 2.0) < (0.25 if thick > 0.0 else 0.62):
			var mid := (a + b) * 0.5
			var radial := mid - centre
			radial -= inward * radial.dot(inward)
			radial = radial.normalized() if radial.length() > 1e-6 else Vector3.ZERO
			var out := (radial * lerpf(0.4, 0.9, _rand01(mid, 3.0)) - inward * lerpf(0.5, 1.0, _rand01(mid, 4.0))).normalized()
			# bench round 1: long petals on a capital's big faces read as white lace; keep them short plates
			var reach := minf(minf(radius * lerpf(0.06, 0.18, _rand01(b, 5.0)), a.distance_to(b) * 1.6 + radius * 0.03), span_len * reach_span)
			if thick > 0.0:
				# Issue 2966 r12: forged plates are uneven in length (a few long, most shorter), so no row of equal
				# wedges stands along the rim and no big pale fold catches the key.
				var rr := _rand01(mid, 22.0)
				reach *= lerpf(0.5, 1.0, rr * rr)
			# under a pixel and a half at the battle camera nobody sees it: skip the geometry
			if reach < min_reach:
				i += maxi(span, 1)
				continue
			var along := b - a
			var a2 := a + out * reach * lerpf(0.55, 1.0, _rand01(a, 6.0)) + along * 0.12
			var b2 := b + out * reach * lerpf(0.35, 0.85, _rand01(b, 7.0)) - along * 0.18
			var tooth := (a2 + b2) * 0.5 + out * reach * lerpf(0.15, 0.45, _rand01(mid, 8.0)) + along * (_rand01(mid, 9.0) - 0.5) * 0.4
			if thick > 0.0:
				# Issue 2966 r9 (Neon look r8: petals read as shoeboxes, their sides nearly as wide as the face): a peeled
				# plate is the outer plate alone, about half the skin's built depth, never more than a tenth of its reach.
				_thick_petal(cap, a, b, a2, b2, out, reach, mid, inward, minf(thick * 0.5, reach * 0.1))
				made += 1
				i += maxi(span, 1)
				continue
			_cap_tri(cap, a, b, b2, CAP_LIP_INSET)
			_cap_tri(cap, a, b2, a2, CAP_LIP_INSET)
			_cap_tri(cap, a2, b2, tooth, CAP_LIP_INSET)
			made += 1
		i += maxi(span, 1)


# Issue 2966 r6 (Neon on the r5 pilot: razor sawtooth spikes and paper plates at the split): a peeled plate with the
# skin's own thickness. Its torn end is uneven teeth with notches, not one spike, and its sides are closed, so it
# reads as bent iron from any angle. The base stays welded to the lip.
static func _thick_petal(cap: Dictionary, a: Vector3, b: Vector3, a2: Vector3, b2: Vector3, out: Vector3, reach: float, mid: Vector3, inward: Vector3, thick: float) -> void:
	var pn := (b - a).cross(a2 - a)
	if pn.length_squared() < 1e-20: return
	pn = pn.normalized()
	if pn.dot(inward) < 0.0: pn = -pn
	# Issue 2966 r8 (Neon look r7: one big flat facet per petal read as pale origami): the plate bends once across its
	# middle (a crease that curls it away from the opening), and its torn end has three uneven teeth, so the light
	# breaks across it like bent iron instead of lighting one flat wedge.
	var bend := -pn * reach * lerpf(0.12, 0.28, _rand01(mid, 15.0))
	var ac := a.lerp(a2, lerpf(0.42, 0.55, _rand01(mid, 16.0))) + bend
	var bc := b.lerp(b2, lerpf(0.4, 0.58, _rand01(mid, 17.0))) + bend * lerpf(0.6, 1.2, _rand01(mid, 18.0))
	var a3 := a2 + bend * 1.6
	var b3 := b2 + bend * 1.4
	# Issue 2966 r12 (Neon look r11: even teeth read as a saw): the torn end's points sit anywhere along it and stand
	# from nearly flush to well out, and some notches cut back into the plate, so no two ends match.
	var t1 := a3.lerp(b3, lerpf(0.08, 0.3, _rand01(mid, 10.0))) + out * reach * lerpf(0.0, 0.32, _rand01(mid, 11.0))
	var n1 := a3.lerp(b3, lerpf(0.32, 0.4, _rand01(mid, 19.0))) - out * reach * lerpf(0.0, 0.12, _rand01(mid, 23.0))
	var t2 := a3.lerp(b3, lerpf(0.42, 0.6, _rand01(mid, 13.0))) + out * reach * lerpf(-0.04, 0.26, _rand01(mid, 14.0))
	var n2 := a3.lerp(b3, lerpf(0.62, 0.74, _rand01(mid, 12.0))) - out * reach * lerpf(0.0, 0.1, _rand01(mid, 24.0))
	var t3 := a3.lerp(b3, lerpf(0.76, 0.94, _rand01(mid, 20.0))) + out * reach * lerpf(-0.02, 0.2, _rand01(mid, 21.0))
	# outline: base a b, crease bc, free end b3 .. a3 with its teeth, crease ac
	var front := PackedVector3Array([a, b, bc, b3, t3, n2, t2, n1, t1, a3, ac])
	var back := PackedVector3Array()
	for k in front.size():
		# The base slides along the cut into the hull; the rest is offset across the plate.
		back.append(front[k] + (inward if k < 2 else pn) * thick)
	var fan := PackedInt32Array([0, 1, 2, 0, 2, 10, 10, 2, 3, 10, 3, 9, 9, 3, 7, 9, 7, 8, 7, 3, 5, 7, 5, 6, 5, 3, 4])
	for fi in range(0, fan.size(), 3):
		var f0 := fan[fi]
		var f1 := fan[fi + 1]
		var f2 := fan[fi + 2]
		_cap_tri(cap, front[f0], front[f1], front[f2], CAP_LIP_INSET)
		_cap_tri(cap, back[f0], back[f2], back[f1], CAP_LIP_INSET)
	for k in front.size():
		var j := (k + 1) % front.size()
		_cap_tri(cap, front[k], back[k], back[j], CAP_LIP_INSET)
		_cap_tri(cap, front[k], back[j], front[j], CAP_LIP_INSET)


# An opening's fit in the ship frame. Sample the real ragged surface at each kit vertex, then stop short of the
# first skin hit behind it. Fitting each vertex matters on tapered bows and on the edges of a long oblique seam.
class SectionFit:
	var centre: Vector3
	var x: Vector3
	var y: Vector3
	var inward: Vector3
	var bounds: AABB
	var opening: TriangleMesh
	var shell: TriangleMesh
	var rooms: TriangleMesh
	var envelope: TriangleMesh
	var depth: float
	var quantum: float
	var samples := {}
	var enclosed := {}

	func point(p: Vector2, at: float) -> Vector3:
		if not samples.has(p):
			var mid := centre + x * p.x + y * p.y
			var span := bounds.size.length()
			var h := opening.intersect_segment(mid - inward * span, mid + inward * span)
			var front: Vector3 = h.get("position", mid)
			var room := depth
			for axis in 3:
				if absf(inward[axis]) < 0.0001: continue
				var stop := bounds.end[axis] if inward[axis] > 0.0 else bounds.position[axis]
				room = minf(room, (stop - front[axis]) / inward[axis])
			room = maxf(0.0, room)
			# Issue 3499: is_same(..., null) returns static bool, avoiding OPCODE_OPERATOR (`!= null`, `== null`, `not <Object>`) bytecode cache races across worker lanes.
			if not is_same(shell, null) and room > quantum * 2.0:
				var hit := shell.intersect_segment(front + inward * quantum * 2.0, front + inward * room)
				if not hit.is_empty():
					var hit_pos: Vector3 = hit["position"]
					room = front.distance_to(hit_pos) * 0.78
			samples[p] = Vector4(front.x, front.y, front.z, room)
		var sample: Vector4 = samples[p]
		return Vector3(sample.x, sample.y, sample.z) + inward * sample.w * at

	func inside(p: Vector3) -> bool:
		if is_same(envelope, null): return true
		if not enclosed.has(p):
			# Require cross-section enclosure (vertical or beam), never bow-to-stern alone:
			# on open-ring hulls, fore/aft rays cross empty space between spine and arcs.
			var cross := (not envelope.intersect_ray(p, Vector3.UP).is_empty() and not envelope.intersect_ray(p, Vector3.DOWN).is_empty()
				or not envelope.intersect_ray(p, Vector3.FORWARD).is_empty() and not envelope.intersect_ray(p, Vector3.BACK).is_empty())
			enclosed[p] = cross and (not envelope.intersect_ray(p, y).is_empty() and not envelope.intersect_ray(p, -y).is_empty()
				or not envelope.intersect_ray(p, x).is_empty() and not envelope.intersect_ray(p, -x).is_empty())
		return enclosed[p]

	func shows_room(footprint: PackedVector2Array, rect: Rect2) -> bool:
		if is_same(rooms, null): return false
		# A fitted room is needed only where the opening does not already look into
		# the ship's own deck or machinery. Count hits in front of this bay's seal.
		var visible := 0
		var tried := 0
		for iy: float in [0.24, 0.43, 0.62, 0.78]:
			for ix: float in [0.20, 0.40, 0.60, 0.80]:
				var p := rect.position + rect.size * Vector2(ix, iy)
				if not Geometry2D.is_point_in_polygon(p, footprint): continue
				tried += 1
				var a := point(p, 0.0)
				var b := point(p, 0.78)
				if not a.is_equal_approx(b) and not rooms.intersect_segment(a, b).is_empty():
					visible += 1
		return visible >= 2 and visible * 3 >= tried


static func _section_envelope(pieces: Array, abort: CutAbort) -> TriangleMesh:
	var faces := PackedVector3Array()
	for pc: Dictionary in pieces:
		var surfs: Array = pc["surfs"]
		for sd: Dictionary in surfs:
			if not bool(sd.get("skin", false)): continue
			_section_faces(sd, faces, abort)
			if not is_same(abort, null) and abort.cancelled(): return null
	return _section_trimesh(faces)


# A Chorus seal can pass the vertex fit but bridge a hollow in the shell. Sample
# the face as well as its edges. Only the welded contact gets a numerical margin.
class FleshCapFit:
	const AXES := [Vector3.UP, Vector3.BACK, Vector3.RIGHT]
	var shell: TriangleMesh
	var weld_epsilon: float
	var faces := PackedVector3Array()
	var enclosed := {}

	func _init(outer_skin: TriangleMesh, length: float) -> void:
		shell = outer_skin
		weld_epsilon = maxf(length * 0.00001, 0.00001)

	func inside(p: Vector3) -> bool:
		if enclosed.has(p): return enclosed[p]
		if faces.is_empty(): faces = shell.get_faces()
		var fits := _contains(p)
		enclosed[p] = fits
		return fits

	func _contains(p: Vector3) -> bool:
		# From inside, the first hit must leave the skin. Require both rays on
		# two axes so one bad edge or opening does not decide containment.
		var inside_axes := 0
		var weld_squared := weld_epsilon * weld_epsilon
		for axis: Vector3 in AXES:
			var exits := 0
			for dir: Vector3 in [axis, -axis]:
				# Start just behind the point to pick up a hit at the weld itself.
				var hit := shell.intersect_ray(p - dir * weld_epsilon, dir)
				if hit.is_empty(): continue
				var hit_pos: Vector3 = hit["position"]
				if p.distance_squared_to(hit_pos) <= weld_squared: return true
				# Godot faces are clockwise. intersect_ray flips its normal to
				# oppose the ray, so recover the outward normal from the face.
				var i := int(hit["face_index"]) * 3
				var outward := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i])
				if outward.dot(dir) > 0.0: exits += 1
			if exits == 2:
				inside_axes += 1
				if inside_axes == 2: return true
		return false

	func face_inside(a: Vector3, b: Vector3, c: Vector3) -> bool:
		if not inside(a) or not inside(b) or not inside(c): return false
		var ab := (a + b) * 0.5
		var bc := (b + c) * 0.5
		var ca := (c + a) * 0.5
		return (inside(ab) and inside(bc) and inside(ca) and inside((a + b + c) / 3.0)
			and inside((a + ab) * 0.5) and inside((b + ab) * 0.5)
			and inside((b + bc) * 0.5) and inside((c + bc) * 0.5)
			and inside((c + ca) * 0.5) and inside((a + ca) * 0.5)
			and inside((a + bc) * 0.5) and inside((b + ca) * 0.5) and inside((c + ab) * 0.5))


static func _section_trim_flesh_face(cap: Dictionary, fit: FleshCapFit, a: Vector3, b: Vector3, c: Vector3,
		ca: Color, cb: Color, cc: Color, depth: int, abort: CutAbort) -> void:
	if not is_same(abort, null) and abort.cancelled(): return
	if fit.face_inside(a, b, c):
		_cap_tri(cap, a, b, c, ca, cb, cc)
		return
	if depth == 0: return
	var ab := (a + b) * 0.5
	var bc := (b + c) * 0.5
	var ac := (c + a) * 0.5
	var cab := ca.lerp(cb, 0.5)
	var cbc := cb.lerp(cc, 0.5)
	var cac := cc.lerp(ca, 0.5)
	_section_trim_flesh_face(cap, fit, a, ab, ac, ca, cab, cac, depth - 1, abort)
	_section_trim_flesh_face(cap, fit, ab, b, bc, cab, cb, cbc, depth - 1, abort)
	_section_trim_flesh_face(cap, fit, ac, bc, c, cac, cbc, cc, depth - 1, abort)
	_section_trim_flesh_face(cap, fit, ab, bc, ac, cab, cbc, cac, depth - 1, abort)


static func _section_trim_flesh(cap: Dictionary, envelope: TriangleMesh, length: float, abort: CutAbort) -> void:
	# Fit the complete patch, including the collar and the shallow fallback.
	# Cut back only the offending portions, to keep the lip and its cut edge
	# together wherever the cap already fits. Keep the original UV chart space.
	# Refine suspect faces to eighths. Don't chase the weld down to floating-point
	# precision: an open crease in the rim can otherwise thrash the cut worker.
	var fit := FleshCapFit.new(envelope, length)
	var verts: PackedVector3Array = cap["v"]
	var colors: PackedColorArray = cap["c"]
	var n := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	for i in range(0, verts.size(), 3):
		if (i & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		_section_trim_flesh_face(n, fit, verts[i], verts[i + 1], verts[i + 2],
			colors[i], colors[i + 1], colors[i + 2], 3, abort)
	for key: String in n: cap[key] = n[key]


static func _section_faces(sd: Dictionary, faces: PackedVector3Array, abort: CutAbort) -> void:
	var arr: Array = sd["arrays"]
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var nv := verts.size()
	var tri_count := idx.size() / 3
	for t in tri_count:
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		var base := t * 3
		var ia := idx[base]
		var ib := idx[base + 1]
		var ic := idx[base + 2]
		if ia < 0 or ia >= nv or ib < 0 or ib >= nv or ic < 0 or ic >= nv:
			continue
		faces.append(verts[ia])
		faces.append(verts[ib])
		faces.append(verts[ic])


static func _section_trimesh(faces: PackedVector3Array) -> TriangleMesh:
	if faces.is_empty(): return null
	var mesh := TriangleMesh.new()
	return mesh if mesh.create_from_faces(faces) else null


static func _section_shell(pc: Dictionary, abort: CutAbort) -> TriangleMesh:
	var surfs: Array = pc["surfs"]
	var skin_only: bool = surfs.any(func(sd: Dictionary) -> bool: return bool(sd.get("skin", false)))
	var faces := PackedVector3Array()
	for sd: Dictionary in surfs:
		if bool(sd.get("interior", false)) or int(sd.get("tur", -1)) >= 0: continue
		if skin_only and not bool(sd.get("skin", false)): continue
		_section_faces(sd, faces, abort)
		if not is_same(abort, null) and abort.cancelled(): return null
	return _section_trimesh(faces)


static func _section_rooms(pc: Dictionary, abort: CutAbort) -> TriangleMesh:
	var faces := PackedVector3Array()
	var surfs: Array = pc["surfs"]
	for sd: Dictionary in surfs:
		if not bool(sd.get("kit_detail", false)): continue
		_section_faces(sd, faces, abort)
		if not is_same(abort, null) and abort.cancelled(): return null
	return _section_trimesh(faces)


# The torn hull keeps the actual kit rooms. Where a break needs a new wall, fit the Interior Kit V2 section
# profiles (girders, bulkhead pass-through and collared machinery) to the real opening and skin.
static func _section_kit(cap: Dictionary, pc: Dictionary, outline: PackedVector3Array, rim: PackedVector3Array, indices: PackedInt32Array,
		polygon: PackedVector2Array, centre: Vector3, x: Vector3, y: Vector3, inward: Vector3, lip_depth: float,
		bounds: AABB, quantum: float, abort: CutAbort) -> bool:
	var rect := Rect2(polygon[0], Vector2.ZERO)
	for p in polygon: rect = rect.expand(p)
	var narrow := minf(rect.size.x, rect.size.y)
	# A slot narrower than three pixels at the battle camera only needs the cold cut face.
	# Hundreds of hairline plating loops on a high-detail hull otherwise get invisible deck meshes.
	if narrow <= maxf(quantum * 8.0, STAGING_UNITS_PER_PIXEL * 3.0) or indices.is_empty(): return false
	var inset := Geometry2D.offset_polygon(polygon, -narrow * 0.04, Geometry2D.JOIN_MITER)
	if inset.is_empty(): return false
	var faces := PackedVector3Array()
	for i in indices: faces.append(outline[i])
	var fit := SectionFit.new()
	fit.opening = TriangleMesh.new()
	if not fit.opening.create_from_faces(faces): return false
	fit.centre = centre
	fit.x = x
	fit.y = y
	fit.inward = inward
	fit.bounds = bounds
	fit.quantum = quantum
	var authored := bool(pc.get("authored", false))
	var kind := int(pc.get("cap_kind", CAP_METAL))
	# Keep the approved Chorus fit and the recessed Glasswright bay. Metal gets a deeper bay, not a slab at the lip.
	var reach := 6.2 if kind == CAP_METAL else (4.0 if authored else 0.56)
	fit.depth = minf(lip_depth * reach, narrow * (0.66 if kind == CAP_METAL else 0.52))
	if authored and kind != CAP_FLESH:
		if not cap.has("rooms"): cap["rooms"] = _section_rooms(pc, abort)
		fit.rooms = cap["rooms"]
		# Let the authored room occupy the mouth. The old depth limit was tied to the
		# lip, placing a false wall across the first row of kit details on thick hulls.
		# SectionFit still clamps each vertex to its first real shell hit.
		var tagged := not is_same(fit.rooms, null)
		var room_depth := minf(narrow * (1.20 if tagged else 0.85), float(pc.get("L", 1.0)) * (0.17 if tagged else 0.13))
		fit.depth = maxf(fit.depth, room_depth)
	fit.envelope = cap.get("envelope")
	if not cap.has("shell"): cap["shell"] = _section_shell(pc, abort)
	fit.shell = cap["shell"]
	var faction := str(pc.get("faction", "sunward"))
	if faction.is_empty(): faction = "sunward"
	var interior_cut: Dictionary = RUPTURE.interior_of(faction).get("cut", {})
	var bend := float(interior_cut.get("bend", 0.0))
	if not is_same(abort, null) and abort.cancelled(): return false
	if kind != CAP_FLESH:
		if not _section_recess(cap, fit, outline, rim, polygon, indices, inset, abort): return false
		# The seal shrinks toward its backing. Keep freestanding modules away
		# from its sloping side faces so they cannot share the liner's plane.
		var inner := Geometry2D.offset_polygon(polygon, -narrow * 0.08, Geometry2D.JOIN_MITER)
		for footprint in inner:
			if not is_same(abort, null) and abort.cancelled(): break
			if fit.shows_room(footprint, rect): continue
			_section_modules(cap, fit, footprint, rect, narrow, kind == CAP_GLASS, faction, bend)
		return true
	if authored:
		# Keep the ship's own organs and hoops in front of an envelope-fitted seal.
		return _section_recess(cap, fit, outline, rim, polygon, indices, inset, abort, true)
	var covered := false
	for footprint in inset:
		if not is_same(abort, null) and abort.cancelled(): break
		covered = true
		# The old hulls have no authored bone; put two curved struts in the membrane opening.
		_section_bone(cap, fit, footprint, rect, narrow)
	return covered


static func _inside_rim(fit: SectionFit, edge: Vector3, candidate: Vector3) -> Vector3:
	if fit.inside(candidate): return candidate
	for t: float in [0.5, 0.25, 0.125]:
		var p := edge.lerp(candidate, t)
		if fit.inside(p): return p
	return edge


# The rim, liner and backing share the same ordered vertices. The recessed bay closes the cut itself,
# not just the inset footprint that holds the freestanding modules.
static func _section_recess(cap: Dictionary, fit: SectionFit, outline: PackedVector3Array, rim: PackedVector3Array,
		polygon: PackedVector2Array, indices: PackedInt32Array, inset: Array[PackedVector2Array], abort: CutAbort,
		strict_rim := false) -> bool:
	var winding := 0.0
	var scale := 0.90
	for i in polygon.size():
		var side := polygon[i].cross(polygon[(i + 1) % polygon.size()])
		if is_zero_approx(side): continue
		if winding != 0.0 and side * winding < 0.0:
			# The centre cannot see every edge. Use the local inset instead of crossing a notch.
			scale = 1.0
			break
		winding = signf(side)
	var mouth := PackedVector3Array()
	var back := PackedVector3Array()
	var has_depth := false
	for i in polygon.size():
		if (i & 63) == 0 and not is_same(abort, null) and abort.cancelled(): return false
		var edge := polygon[i]
		var q := edge * scale if scale < 1.0 else _section_inset_point(edge, inset)
		var p := fit.point(q, 0.88)
		# Pull both sides of the liner inside tapered skin before welding it to the lip.
		var lip_uv := edge.lerp(q, 0.38)
		var lip := fit.point(lip_uv, 0.13)
		if not fit.inside(lip):
			if strict_rim:
				lip = _inside_rim(fit, outline[i], lip)
			else:
				# Pull a rejected corner inward along the opening, never toward the outside point (issue 3374).
				var rim_in := fit.point(q, 0.0)
				lip = fit.point(lip_uv, 0.04)
				if not fit.inside(lip): lip = fit.point(q, 0.04)
				if not fit.inside(lip): lip = rim_in
				if not fit.inside(lip): lip = outline[i].move_toward(rim_in, fit.quantum * 4.0)
				if not fit.inside(lip): return false
		if not fit.inside(p):
			# Step back toward the skin at a tight corner without punching a hole in the backing.
			# The Chorus strict path keeps its accepted depths; the other factions may step to the skin (issue 3374).
			for depth: float in ([0.66, 0.44, 0.22] if strict_rim else [0.66, 0.44, 0.22, 0.08, 0.0]):
				p = fit.point(q, depth)
				if fit.inside(p): break
			# Where no depth fits, pull inward along the opening instead of stepping toward an outside point.
			if not fit.inside(p):
				if strict_rim:
					p = _inside_rim(fit, outline[i], p)
				else:
					var rim_in := fit.point(q, 0.0)
					p = outline[i].move_toward(rim_in, fit.quantum * 8.0)
					if not fit.inside(p): p = lip
					if not fit.inside(p): return false
		has_depth = has_depth or (p - fit.point(q, 0.0)).dot(fit.inward) > fit.quantum * 2.0
		mouth.append(lip)
		back.append(p)
	if not has_depth: return false
	if not is_same(fit.shell, null):
		_section_clear_backing(fit, back, mouth, indices, abort)
	var patch := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	var wall := Color(CAP_WALL.r, CAP_WALL.g, 0.88)
	for i in range(0, indices.size(), 3):
		_cap_lit_tri(patch, back[indices[i]], back[indices[i + 1]], back[indices[i + 2]], -fit.inward,
			wall, wall, wall)
	var near := Color(CAP_WALL.r, CAP_WALL.g, 0.13)
	var far := Color(CAP_WALL.r, CAP_WALL.g, 0.86)
	var orientation := -1.0 if Geometry2D.is_polygon_clockwise(polygon) else 1.0
	for i in mouth.size():
		var j := (i + 1) % mouth.size()
		var edge := polygon[j] - polygon[i]
		var cavity := (fit.x * -edge.y + fit.y * edge.x) * orientation
		_cap_lit_tri(patch, mouth[i], mouth[j], back[j], cavity, near, near, far)
		_cap_lit_tri(patch, mouth[i], back[j], back[i], cavity, near, far, far)
	# If the fit rejected a face, let the caller use the complete shallow seal, never a partial bay.
	var patch_v: PackedVector3Array = patch["v"]
	if patch_v.size() != indices.size() + rim.size() * 6: return false
	for i in rim.size(): rim[i] = mouth[i]
	var cap_v: PackedVector3Array = cap["v"]
	cap_v.append_array(patch_v)
	cap["v"] = cap_v
	var cap_n: PackedVector3Array = cap["n"]
	cap_n.append_array(patch["n"] as PackedVector3Array)
	cap["n"] = cap_n
	var cap_c: PackedColorArray = cap["c"]
	cap_c.append_array(patch["c"] as PackedColorArray)
	cap["c"] = cap_c
	return true


static func _section_clear_backing(fit: SectionFit, back: PackedVector3Array, mouth: PackedVector3Array,
		indices: PackedInt32Array, abort: CutAbort) -> void:
	# The tapered skin can run nearly parallel to an interpolated backing
	# triangle even when its three fit points are inside. Pull that triangle
	# off the shell together with its shared liner vertices, leaving the lip welded.
	var gap := clampf(fit.bounds.size.length() * 0.0007, 0.004, 0.016)
	var close := {}
	for i in range(0, indices.size(), 3):
		if (i & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		var a := back[indices[i]]
		var b := back[indices[i + 1]]
		var c := back[indices[i + 2]]
		var n := (b - a).cross(c - a).normalized()
		if n.is_zero_approx(): continue
		var p := (a + b + c) / 3.0
		var h := fit.shell.intersect_segment(p - n * gap, p + n * gap)
		if h.is_empty(): continue
		var hit_nrm: Vector3 = h["normal"]
		if absf(n.dot(hit_nrm)) < 0.90: continue
		for j in range(i, i + 3): close[indices[j]] = true
	for i: int in close:
		var toward := mouth[i] - back[i]
		# Do not pull a backing across its room to fix a subpixel contact, and never push it outside the envelope.
		var moved := back[i] + fit.inward * (-minf(gap * 3.0, maxf(0.0, -toward.dot(fit.inward)) * 0.12))
		if fit.inside(moved): back[i] = moved


static func _section_inset_point(edge: Vector2, inset: Array[PackedVector2Array]) -> Vector2:
	var nearest := edge
	var best := INF
	for footprint in inset:
		for i in footprint.size():
			var p := Geometry2D.get_closest_point_to_segment(edge, footprint[i], footprint[(i + 1) % footprint.size()])
			var d := edge.distance_squared_to(p)
			if d >= best: continue
			best = d
			nearest = p
	# Retain a little of the original edge so two rim vertices cannot collapse onto one inset corner.
	return edge.lerp(nearest, 0.90)


static func _section_modules(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, rect: Rect2,
		narrow: float, glass: bool, faction: String, bend: float) -> void:
	var left := rect.position.x
	var floor_y := rect.position.y
	var w := rect.size.x
	var h := rect.size.y
	var t := narrow * (0.076 if glass else 0.043)
	if glass:
		var levels := PackedFloat32Array([0.20, 0.49, 0.76])
		for k in levels.size():
			var vertical := floor_y + h * levels[k]
			var deck := Rect2(left, vertical - t, w, 2.0 * t)
			var front := 0.23 + 0.18 * k
			_section_members(cap, fit, footprint, deck, front, front + 0.10, CAP_DECK, bend)
		var across_t := PackedFloat32Array([0.23, 0.54, 0.78])
		for k in across_t.size():
			var across := left + w * across_t[k]
			_section_members(cap, fit, footprint, Rect2(across - t * 0.62, floor_y, t * 1.24, h),
				0.39 + 0.085 * k, 0.54 + 0.085 * k, CAP_RIB, bend * -0.45)
	else:
		# Deck slabs have a deeper run and a separate flange underneath. The rear portal is open,
		# not a flat bulkhead with a picture of a doorway.
		for k in 2:
			var vertical := floor_y + h * (0.24 + 0.42 * k)
			var front := 0.25 + 0.14 * k
			var skew := bend * 1.5 * (1.0 if k == 0 else -1.0)
			_section_members(cap, fit, footprint, Rect2(left, vertical - t * 0.4, w, t * 0.8),
				front, 0.78, CAP_DECK, skew)
			_section_members(cap, fit, footprint, Rect2(left, vertical - t * 1.24, w, t * 0.68),
				front + 0.06, 0.51 + 0.13 * k, CAP_RIB, skew)
		var portal_w := w * (0.62 if faction == "meridian" else 0.53)
		var portal := Rect2(Vector2(left + (w - portal_w) * 0.45, floor_y + h * 0.28), Vector2(portal_w, h * 0.36))
		for edge_x: float in [portal.position.x, portal.end.x]:
			var skew := (edge_x - portal.get_center().x) * 0.74 if faction == "eclipse" else bend * t * 1.8
			# Legs terminate below the header. A stacked pair with the same back
			# plane stamped two triangles across each upper corner.
			var leg := Rect2(edge_x - t, portal.position.y, 2.0 * t, portal.size.y - t * 0.54)
			var corners := PackedVector2Array([leg.position, Vector2(leg.end.x, leg.position.y),
				leg.end - Vector2(skew, 0.0), Vector2(leg.position.x - skew, leg.end.y)])
			_section_profile(cap, fit, footprint, corners, 0.50, 0.73, CAP_RIB)
		_section_members(cap, fit, footprint, Rect2(portal.position.x, portal.end.y - t * 0.5, portal.size.x, t),
			0.51, 0.73, CAP_RIB)
	# A nested collar and a smaller inset lens/cap are separate solids at the back of one bay.
	# Use the kit's hexagonal crystal section for glass and octagonal machinery collars for metal.
	var centre := Vector2(left + w * (0.38 if glass else 0.63), floor_y + h * (0.36 if glass else 0.47))
	var radius := narrow * (0.11 if glass else 0.12)
	var sides := 6 if glass else 8
	var collar := PackedVector2Array()
	var lens := PackedVector2Array()
	for i in sides:
		var radial := Vector2.from_angle(TAU * float(i) / float(sides))
		collar.append(centre + radial * radius)
		lens.append(centre + radial * radius * 0.56)
	_section_profile(cap, fit, footprint, collar, 0.68, 0.84, CAP_MACHINERY)
	_section_profile(cap, fit, footprint, lens, 0.62, 0.672, CAP_CORE)


static func _section_members(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, strip: Rect2,
		front: float, back: float, role: Color, skew := 0.0) -> void:
	var corners := PackedVector2Array([strip.position, Vector2(strip.end.x, strip.position.y),
		strip.end, Vector2(strip.position.x, strip.end.y)])
	var rise := minf(strip.size.x, strip.size.y) * skew
	corners[1].y += rise
	corners[2].y += rise
	_section_profile(cap, fit, footprint, corners, front, back, role)


static func _section_profile(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, profile: PackedVector2Array,
		front: float, back: float, role: Color) -> void:
	for clipped in Geometry2D.intersect_polygons(footprint, profile):
		_section_loft(cap, fit, clipped, front, back, role, true)


static func _section_loft(cap: Dictionary, fit: SectionFit, ring: PackedVector2Array, front: float, back: float, role: Color,
		whole := false) -> bool:
	# Godot culls clockwise. Keep the volume's outward normals even if the
	# source loop or its clipping op returned the opposite winding.
	if whole and Geometry2D.is_polygon_clockwise(ring) != (fit.x.cross(fit.y).dot(fit.inward) < 0.0):
		ring = ring.duplicate()
		ring.reverse()
	var tris := Geometry2D.triangulate_polygon(ring)
	if tris.is_empty(): return false
	var a := PackedVector3Array()
	var b := PackedVector3Array()
	for p in ring:
		a.append(fit.point(p, front))
		b.append(fit.point(p, back))
	var cap_v: PackedVector3Array = cap["v"]
	var first := cap_v.size()
	for i in range(0, tris.size(), 3):
		var rev := whole and fit.x.cross(fit.y).dot(fit.inward) < 0.0
		var j := tris[i + (2 if rev else 1)]
		var k := tris[i + (1 if rev else 2)]
		_section_tri(cap, fit, a[tris[i]], a[j], a[k], role, front, front, front)
		_section_tri(cap, fit, b[tris[i]], b[k], b[j], role, back, back, back)
	cap_v = cap["v"]
	if cap_v.size() == first: return false
	for i in ring.size():
		var j := (i + 1) % ring.size()
		_section_tri(cap, fit, a[i], b[i], b[j], role, front, back, back)
		_section_tri(cap, fit, a[i], b[j], a[j], role, front, back, front)
	# Keep a fitted module only when all of its faces fit. A clipped face cannot be left open.
	cap_v = cap["v"]
	if whole and cap_v.size() - first != (tris.size() + ring.size() * 3) * 2:
		cap_v.resize(first)
		cap["v"] = cap_v
		var cap_n: PackedVector3Array = cap["n"]
		cap_n.resize(first)
		cap["n"] = cap_n
		var cap_c: PackedColorArray = cap["c"]
		cap_c.resize(first)
		cap["c"] = cap_c
		return false
	return true


static func _section_tri(cap: Dictionary, fit: SectionFit, a: Vector3, b: Vector3, c: Vector3,
		role: Color, da: float, db: float, dc: float) -> void:
	if fit.inside(a) and fit.inside(b) and fit.inside(c) and fit.inside((a + b + c) / 3.0):
		_cap_tri(cap, a, b, c, Color(role.r, role.g, da), Color(role.r, role.g, db), Color(role.r, role.g, dc))


static func _section_bone(cap: Dictionary, fit: SectionFit, polygon: PackedVector2Array, rect: Rect2, narrow: float) -> void:
	for level: float in [0.32, 0.62]:
		var h := rect.position.y + rect.size.y * level
		var crossings := PackedFloat32Array()
		for i in polygon.size():
			var a := polygon[i]
			var b := polygon[(i + 1) % polygon.size()]
			if (a.y <= h and b.y > h) or (b.y <= h and a.y > h):
				crossings.append(lerpf(a.x, b.x, (h - a.y) / (b.y - a.y)))
		crossings.sort()
		for i in range(0, crossings.size() - 1, 2):
			var lo := crossings[i]
			var hi := crossings[i + 1]
			var wa := minf(narrow * 0.024, minf((hi - lo) * 0.045, fit.depth * 0.08))
			var a := fit.point(Vector2(lerpf(lo, hi, 0.13), h), 0.65)
			var m := fit.point(Vector2(lerpf(lo, hi, 0.48), h), 0.38)
			var b := fit.point(Vector2(lerpf(lo, hi, 0.87), h), 0.72)
			_cap_bone(cap, a, m, -fit.inward, wa, wa * 1.22)
			_cap_bone(cap, m, b, -fit.inward, wa * 1.22, wa * 0.64)


static func _cap_lit_tri(cap: Dictionary, a: Vector3, b: Vector3, c: Vector3, facing: Vector3,
		ca: Color, cb: Color, cc: Color) -> void:
	if (c - a).cross(b - a).dot(facing) < 0.0:
		_cap_tri(cap, a, c, b, ca, cc, cb)
	else:
		_cap_tri(cap, a, b, c, ca, cb, cc)


static func _cap_tri(cap: Dictionary, a: Vector3, b: Vector3, c: Vector3, color: Color,
		color_b := Color.TRANSPARENT, color_c := Color.TRANSPARENT) -> void:
	var n := (c - a).cross(b - a)   # Godot's front face is clockwise.
	if not a.is_finite() or not b.is_finite() or not c.is_finite() or n.length_squared() < 1e-20: return
	n = n.normalized()
	var cap_v: PackedVector3Array = cap["v"]
	var cap_n: PackedVector3Array = cap["n"]
	var cap_c: PackedColorArray = cap["c"]
	cap_v.append(a)
	cap_v.append(b)
	cap_v.append(c)
	cap_n.append(n)
	cap_n.append(n)
	cap_n.append(n)
	cap_c.append(color)
	cap_c.append(color if color_b.a == 0.0 else color_b)
	cap_c.append(color if color_c.a == 0.0 else color_c)
	cap["v"] = cap_v
	cap["n"] = cap_n
	cap["c"] = cap_c


# Stage 7's Interior Kit V2 uses one trim repeat per 5.5 percent of hull length.
static func _section_texel_scale(length: float) -> float:
	return 1.0 / maxf(length * 0.055, 0.001)


static func _cut_texel_maps(surfs: Array) -> Vector2:
	# Read texture sizes on the main thread. Cap charts must meet the hull
	# atlas density even when the cap samples a smaller repeating trim.
	var hull_pixels := 0.0
	for sd: Dictionary in surfs:
		if not sd.get("skin", false): continue
		var mat: Material = sd["mat"]
		if mat != null and mat.has_meta("fx_hull_source"): mat = mat.get_meta("fx_hull_source")
		if mat is BaseMaterial3D and mat.albedo_texture != null:
			var size: Vector2 = mat.albedo_texture.get_size()
			hull_pixels = maxf(hull_pixels, sqrt(size.x * size.y))
	var trim_pixels := INF
	for tex in _section_finish_maps({"surfs": surfs}):
		if tex != null: trim_pixels = minf(trim_pixels, minf(tex.get_width(), tex.get_height()))
	return Vector2(hull_pixels, 0.0 if is_inf(trim_pixels) else trim_pixels)


# RMS texels per unit over the hull skin's mapped world area. Ignore
# degenerate triangles but count valid geometry with zero UV area.
static func _hull_texel_density(surfs: Array, pixels: float, abort: CutAbort = null) -> float:
	if pixels <= 0.0: return 0.0
	var area := 0.0
	var uv_area := 0.0
	for sd: Dictionary in surfs:
		if not bool(sd.get("skin", false)): continue
		var arr: Array = sd["arrays"]
		if not arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array: continue
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var xf: Transform3D = sd.get("xf", Transform3D.IDENTITY)
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array(range(v.size()))
		for i in range(0, idx.size(), 3):
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return 0.0
			var a := idx[i]
			var b := idx[i + 1]
			var c := idx[i + 2]
			var measure := (xf.basis * (v[b] - v[a])).cross(xf.basis * (v[c] - v[a])).length()
			if measure <= 1e-12: continue
			area += measure
			uv_area += absf((uv[b] - uv[a]).cross(uv[c] - uv[a]))
	return pixels * sqrt(uv_area / area) if area > 0.0 else 0.0


# A dominant-axis chart cannot collapse on the face it describes. Keep the chart
# in ship space, so neighbouring triangles on a flat deck sample the same trim.
static func _section_chart(n: Vector3) -> Vector2i:
	var a := n.abs()
	if a.x >= maxf(a.y, a.z): return Vector2i(2, 1)
	return Vector2i(0, 2 if a.y >= a.z else 1)


static func _section_frame(n: Vector3, u: Vector3, v: Vector3) -> Vector4:
	var t := u.slide(n).normalized()
	if t.length_squared() < 0.5: t = n.cross(v).normalized()
	return Vector4(t.x, t.y, t.z, -1.0 if n.cross(t).dot(v) < 0.0 else 1.0)


# Issue 3599: compute scalar-double longest-edge residual-cancelled UVs for sub-texel and
# extreme-aspect slivers so 32-bit PackedVector2Array storage keeps ~15 digits of along-edge
# apex precision (exact double-precision stretch ~1.000000). A bounded 5-entry 1-ULP parity
# tie-break resolves float32 subtraction ties on 1-ULP triangles without moving away from
# exact isometry or running on normal slivers.
static func _section_sliver_uvs(va: Vector3, vb: Vector3, vc: Vector3, ref_n: Vector3, scale: float, out_uv: PackedVector2Array) -> Vector3:
	var ax: float = float(va.x)
	var ay: float = float(va.y)
	var az: float = float(va.z)
	var bx: float = float(vb.x)
	var by: float = float(vb.y)
	var bz: float = float(vb.z)
	var cx: float = float(vc.x)
	var cy: float = float(vc.y)
	var cz: float = float(vc.z)
	var abx: float = bx - ax
	var aby: float = by - ay
	var abz: float = bz - az
	var acx: float = cx - ax
	var acy: float = cy - ay
	var acz: float = cz - az
	var bcx: float = cx - bx
	var bcy: float = cy - by
	var bcz: float = cz - bz
	var d_ab2: float = abx * abx + aby * aby + abz * abz
	var d_ac2: float = acx * acx + acy * acy + acz * acz
	var d_bc2: float = bcx * bcx + bcy * bcy + bcz * bcz
	var k0: int = 0
	var k1: int = 1
	var k2: int = 2
	var e1x: float = abx
	var e1y: float = aby
	var e1z: float = abz
	var e2x: float = acx
	var e2y: float = acy
	var e2z: float = acz
	var max_e2: float = d_ab2
	if d_bc2 > max_e2 and d_bc2 >= d_ac2:
		k0 = 1
		k1 = 2
		k2 = 0
		e1x = bcx
		e1y = bcy
		e1z = bcz
		e2x = -abx
		e2y = -aby
		e2z = -abz
		max_e2 = d_bc2
	elif d_ac2 > max_e2:
		k0 = 2
		k1 = 0
		k2 = 1
		e1x = -acx
		e1y = -acy
		e1z = -acz
		e2x = -bcx
		e2y = -bcy
		e2z = -bcz
		max_e2 = d_ac2
	if max_e2 <= 1e-60:
		out_uv[0] = Vector2.ZERO
		out_uv[1] = Vector2.ZERO
		out_uv[2] = Vector2.ZERO
		return Vector3.ZERO
	var run: float = sqrt(max_e2)
	var ux: float = e1x / run
	var uy: float = e1y / run
	var uz: float = e1z / run
	var d0: float = e2x * ux + e2y * uy + e2z * uz
	var d1: float = run - d0
	var alpha: float = d0 / run
	var rx: float = e1y * e2z - e1z * e2y
	var ry: float = e1z * e2x - e1x * e2z
	var rz: float = e1x * e2y - e1y * e2x
	var rise: float = sqrt(rx * rx + ry * ry + rz * rz) / run
	var sign_h: float = 1.0 if (rx * float(ref_n.x) + ry * float(ref_n.y) + rz * float(ref_n.z)) >= 0.0 else -1.0
	var v_apex: float = sign_h * rise * scale
	var base_uv0: Vector2 = Vector2(-d0 * scale, 0.0)
	var base_uv1: Vector2 = Vector2(d1 * scale, 0.0)
	var u0_f32: float = float(base_uv0.x)
	var u1_f32: float = float(base_uv1.x)
	var u_apex0: float = (u1_f32 - u0_f32) * alpha + u0_f32
	var base_uv2: Vector2 = Vector2(u_apex0, v_apex)
	out_uv[k0] = base_uv0
	out_uv[k1] = base_uv1
	out_uv[k2] = base_uv2
	var ab32: Vector3 = vb - va
	var ac32: Vector3 = vc - va
	var area32: float = ab32.cross(ac32).length()
	if area32 <= 1e-12 or scale <= 0.0:
		return Vector3(ux, uy, uz)
	var run32: float = ab32.length()
	var rise32: float = area32 / run32
	var inv_run32: float = 1.0 / run32
	var proj32: float = ac32.dot(ab32 / run32)
	# 0.75 * 2^-23 lies strictly inside [0.75, 1.5) ULPs for every normal float32 mantissa in [1, 2).
	var step0: float = absf(u0_f32) * 8.940696716308594e-8
	var step1: float = absf(u1_f32) * 8.940696716308594e-8
	var best_r: float = INF
	var best_uv0: Vector2 = base_uv0
	var best_uv1: Vector2 = base_uv1
	var best_uv2: Vector2 = base_uv2
	for step: int in 5:
		var cand_uv0: Vector2 = base_uv0
		var cand_uv1: Vector2 = base_uv1
		var cand_uv2: Vector2 = base_uv2
		if step > 0:
			var s0: float = 0.0
			var s1: float = 0.0
			if step == 1: s1 = 1.0
			elif step == 2: s0 = 1.0
			elif step == 3: s1 = -1.0
			else: s0 = -1.0
			cand_uv0 = Vector2(u0_f32 + s0 * step0, 0.0)
			cand_uv1 = Vector2(u1_f32 + s1 * step1, 0.0)
			var cl: float = -float(cand_uv0.x)
			var cr: float = float(cand_uv1.x)
			var ca: float = (cl + cr) * alpha - cl
			cand_uv2 = Vector2(ca, v_apex)
			out_uv[k0] = cand_uv0
			out_uv[k1] = cand_uv1
			out_uv[k2] = cand_uv2
		var sv: Vector2 = (out_uv[1] - out_uv[0]) * inv_run32
		var tv: Vector2 = ((out_uv[2] - out_uv[0]) - sv * proj32) / rise32
		var det: float = absf(sv.cross(tv))
		var sum_sq: float = sv.length_squared() + tv.length_squared()
		var best_sq: float = 0.5 * (sum_sq + sqrt(maxf(0.0, sum_sq * sum_sq - 4.0 * det * det)))
		var worst: float = det / sqrt(maxf(best_sq, 1e-24))
		var ratio: float = sqrt(maxf(best_sq, 0.0)) / maxf(worst, 1e-24)
		if is_finite(worst) and worst >= scale * 0.5 and ratio < best_r:
			best_r = ratio
			best_uv0 = cand_uv0
			best_uv1 = cand_uv1
			best_uv2 = cand_uv2
			if best_r <= 1.15 and worst >= scale * 0.90:
				break
	out_uv[k0] = best_uv0
	out_uv[k1] = best_uv1
	out_uv[k2] = best_uv2
	return Vector3(ux, uy, uz)


static func _section_cap_charts(arr: Array, scale: float, abort: CutAbort, exact := false) -> void:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var uv := PackedVector2Array()
	var tangents := PackedFloat32Array()
	uv.resize(verts.size())
	tangents.resize(verts.size() * 4)
	var sliver_uv := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	for i in range(0, verts.size(), 3):
		if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
		var axes := _section_chart(normals[i])
		var u := Vector3.ZERO
		var v := Vector3.ZERO
		u[axes.x] = 1.0
		v[axes.y] = 1.0
		var origin := Vector3.ZERO
		var phase := Vector2.ZERO
		var local_frame := false
		if exact:
			u = u.slide(normals[i]).normalized()
			v = normals[i].cross(u)
			origin = verts[i]
			var ab := verts[i + 1] - origin
			var ac := verts[i + 2] - origin
			var max_edge_sq := maxf(ab.length_squared(), maxf(ac.length_squared(), (ac - ab).length_squared()))
			var cross_v := ab.cross(ac)
			var area_sq := cross_v.length_squared()
			# Issue 3599: center phase in [-0.5, 0.5) on normal triangles, and project sub-texel or
			# extreme-aspect slivers onto a scalar-double longest-edge residual-cancelled UV frame so
			# diagonal long runs never cancel the short altitude or introduce along-edge shear.
			if area_sq > 0.0 and area_sq * scale * scale >= max_edge_sq * 1e-8 and area_sq >= max_edge_sq * max_edge_sq * 1e-8:
				phase = Vector2(fposmod(origin.dot(u) * scale + 0.5, 1.0) - 0.5, fposmod(origin.dot(v) * scale + 0.5, 1.0) - 0.5)
			else:
				local_frame = true
				var sliver_u: Vector3 = _section_sliver_uvs(origin, verts[i + 1], verts[i + 2], normals[i], scale, sliver_uv)
				if sliver_u.length_squared() > 0.5:
					u = sliver_u
					var vn := normals[i].cross(u)
					if vn.length_squared() > 1e-12: v = vn.normalized()
		var t := _section_frame(normals[i], v.cross(normals[i]) * signf(v.cross(normals[i]).dot(u)), v)
		if local_frame:
			uv[i] = sliver_uv[0]
			uv[i + 1] = sliver_uv[1]
			uv[i + 2] = sliver_uv[2]
			for j in range(i, i + 3):
				for k in 4: tangents[j * 4 + k] = t[k]
		else:
			for j in range(i, i + 3):
				var p := verts[j] - origin
				uv[j] = (Vector2(p.dot(u), p.dot(v)) if exact else Vector2(p[axes.x], p[axes.y])) * scale + phase
				for k in 4: tangents[j * 4 + k] = t[k]
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TANGENT] = tangents


# Preserve the artist's trim on good triangles. Legacy exports with all-zero UVs,
# and individual broken UV faces in newer exports, get a real local chart instead.
# Split only the corners that need a different frame. Positions and triangle order stay put.
static func _section_room_charts(arr: Array, scale: float, project: bool, abort: CutAbort, exact := false) -> bool:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var count := verts.size()
	var indices: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array else PackedVector3Array()
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array else PackedVector2Array()
	var tangents: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array else PackedFloat32Array()
	var colors: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] is PackedColorArray else PackedColorArray()
	var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2] if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array else PackedVector2Array()
	var has_uv := uv.size() == verts.size()
	var has_tangents := tangents.size() == verts.size() * 4 and normals.size() == verts.size()
	normals.resize(verts.size())
	uv.resize(verts.size())
	tangents.resize(verts.size() * 4)
	var sliver_uv := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	for i in range(0, indices.size(), 3):
		if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return false
		var ia := indices[i]
		var ib := indices[i + 1]
		var ic := indices[i + 2]
		var ab := verts[ib] - verts[ia]
		var ac := verts[ic] - verts[ia]
		var n := ac.cross(ab).normalized()
		if n.is_zero_approx(): continue
		var ub := uv[ib] - uv[ia]
		var uc := uv[ic] - uv[ia]
		var det := ub.cross(uc)
		var chart := project or not has_uv or not is_finite(det) or absf(det) < 1e-10
		if not chart and has_tangents:
			var valid := true
			for id: int in [ia, ib, ic]:
				var t := Vector3(tangents[id * 4], tangents[id * 4 + 1], tangents[id * 4 + 2])
				if not t.is_finite() or t.slide(normals[id]).length_squared() < 0.25:
					valid = false
					break
			if valid: continue
		var axes := _section_chart(n)
		var u := Vector3.ZERO
		var v := Vector3.ZERO
		if chart:
			u[axes.x] = 1.0
			v[axes.y] = 1.0
			if exact:
				u = u.slide(n).normalized()
				v = n.cross(u)
			else:
				u = v.cross(n) * signf(v.cross(n).dot(u))
		else:
			u = (ab * uc.y - ac * ub.y) * signf(det)
			v = (ac * ub.x - ab * uc.x) * signf(det)
		var phase := Vector2.ZERO
		var local_frame := false
		if exact and chart:
			var origin := verts[ia]
			var max_edge_sq := maxf(ab.length_squared(), maxf(ac.length_squared(), (ac - ab).length_squared()))
			var cross_v := ab.cross(ac)
			var area_sq := cross_v.length_squared()
			if area_sq > 0.0 and area_sq * scale * scale >= max_edge_sq * 1e-8 and area_sq >= max_edge_sq * max_edge_sq * 1e-8:
				phase = Vector2(fposmod(origin.dot(u) * scale + 0.5, 1.0) - 0.5, fposmod(origin.dot(v) * scale + 0.5, 1.0) - 0.5)
			else:
				local_frame = true
				var sliver_u: Vector3 = _section_sliver_uvs(origin, verts[ib], verts[ic], n, scale, sliver_uv)
				if sliver_u.length_squared() > 0.5:
					u = sliver_u
					var vn := n.cross(u)
					if vn.length_squared() > 1e-12: v = vn.normalized()
		for j in range(i, i + 3):
			var id := indices[j]
			var p := verts[id]
			var nn := normals[id] if not normals[id].is_zero_approx() else n
			var t := _section_frame(nn, u, v)
			indices[j] = verts.size()
			verts.append(p)
			normals.append(nn)
			if local_frame:
				uv.append(sliver_uv[j - i])
			else:
				var q := p - verts[ia]
				var projected_uv := Vector2(q.dot(u), q.dot(v)) if exact else Vector2(p[axes.x], p[axes.y])
				uv.append(projected_uv * scale + phase if chart else uv[id])
			tangents.append_array(PackedFloat32Array([t.x, t.y, t.z, t.w]))
			if not colors.is_empty(): colors.append(colors[id])
			if not uv2.is_empty(): uv2.append(uv2[id])
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = indices
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TANGENT] = tangents
	if not colors.is_empty(): arr[Mesh.ARRAY_COLOR] = colors
	if not uv2.is_empty(): arr[Mesh.ARRAY_TEX_UV2] = uv2
	return verts.size() != count


static func _cap_bone(cap: Dictionary, a: Vector3, b: Vector3, n: Vector3, wa: float, wb: float) -> void:
	if a.distance_squared_to(b) < 1e-12: return
	var side := (b - a).normalized().cross(n).normalized()
	var up := side.cross((b - a).normalized())
	var ra := PackedVector3Array()
	var rb := PackedVector3Array()
	var col := CAP_RIB
	for i in 6:
		var radial := side * cos(TAU * i / 6.0) + up * sin(TAU * i / 6.0)
		ra.append(a + radial * wa)
		rb.append(b + radial * wb)
	for i in 6:
		var j := (i + 1) % 6
		_cap_tri(cap, ra[i], ra[j], rb[j], col)
		_cap_tri(cap, ra[i], rb[j], rb[i], col)
	for i in range(1, 5):
		_cap_tri(cap, ra[0], ra[i + 1], ra[i], col)
		_cap_tri(cap, rb[0], rb[i], rb[i + 1], col)


# ---------------------------------------------------------------- the death

# fx.death books this under prof "death" (issue 616: it was booked here as well, so the profile showed twice the time).
static func death(fx, s, cause: String, kill: Dictionary = {}) -> float:
	if not s.dead and not s.gone:
		s.set_meta("death_kill", kill)
	return _death_inner(fx, s, cause)


static func _death_inner(fx, s, cause: String) -> float:
	if s.dead or s.gone: return 0.0
	s.dead = true
	s.set_meta("death_gen", _next_gen(fx))
	var T: float = fx.now
	s.set_meta("death_wall_usec", Time.get_ticks_usec())   # issue 1232: the break's wait for a late cut is in real time
	s.remove_collider()
	s.set_meta("death_cause", cause)   # issue 1586 (fx_death_beats.gd)
	var wet := rupture_palette(s)
	if cause == "melt" and s.faction != "chorus" and wet.is_empty(): s.set_meta("death_melt", true)
	var debris_spec := _debris_spec(s)
	debris_spec["gen"] = int(s.get_meta("death_gen"))   # issue 4135: these plates go with this death's wreck, no other
	var surface := _rupture_anchor(s) if not s.squadron else _small_hit(fx, s)
	if not surface.is_empty():
		debris_spec["surface_finish"] = FRAGMENTS.source(s, s.to_world(surface.p), s.dir_world(surface.n), true)
	if s.squadron:
		return _wing_death(fx, s)
	# a metal acid kill's break and cook-off spark in its faction's colours (Neon on PR 1646); a Chorus acid kill stays green
	var tint := dcol(s, "spark", FLOOK_W.core(s.faction)) if cause != "melt" else (boom_col(s, "spark", FLOOK_W.core(s.faction)) if melting(s) else FLOOK_W.core(s.faction))
	if _glass_shard_death(s) and cause not in ["dark", "hulk"]:
		var glass_origin := _glass_tell_origin(fx, s)
		if glass_origin.is_finite(): s.set_meta("glass_tell_origin", glass_origin)
	_power_down(fx, s)
	s.set_meta("death_start", T)
	var motion: Transform3D = s.hull_motion()
	s.set_meta("death_hull_motion", motion)
	if _uses_label_split(s):
		_freeze_label_frames(s, motion.affine_inverse() * s.root.global_transform.affine_inverse())
	# A ship dies once per battle. Use its ID and the fatal event, not the playback clock or RNG state.
	var kill: Dictionary = s.get_meta("death_kill", {})
	s.set_meta("death_picture_seed", hash([fx.rng.seed, s.id, cause, kill.get("by"), kill.get("weapon")]))
	if s.death_tier == "capital":
		s.set_meta("death_lean", _capital_lean(s))
	s.engine_level = 0.0
	if not s.death_big: s._eng_cur = 0.0
	if s.death_big and wet.is_empty():
		# The tell starts inside the ship: the drive flares about a third brighter for two frames, then goes black.
		s._eng_cur = maxf(s._eng_cur, 1.0) * 1.33
		s.set_meta("death_flare_until", T + 2.0 / 60.0)
	if (s.faction == "chorus" or not wet.is_empty()):
		s.set_meta("death_organic", true)
		s.set_meta("death_hulk", false)
		s.set_meta("death_spore_next", T)
		if not wet.is_empty():
			s.set_meta("death_rupture", wet)
			var anchor := _rupture_anchor(s)
			s.set_meta("death_rupture_anchor", anchor)
			if anchor.is_empty():
				_rupture_miss(fx)
		if "_vel" in s.root: s.set_meta("death_velocity", s.root.get("_vel"))
		_prepare_death_cut(fx, s, "rupture")
		if not s.death_big:
			s.set_meta("death_split", T + 0.35)
			fx.later(T + 0.35, func l_break_up() -> void: _break_up_when_ready(fx, s, "rupture", s.fac.damage_glow, T + 2.85))
			BEATS.cause_cues(fx, s, cause, T, 0.35)   # issue 1586: a ram or the star's pull still shows on the rupture
			return 0.95
		# Issue 1238 (F5.1): a Chorus cruiser, capital or Bio-Titan swells and bleeds spores for its class's length before
		# the skin gives, so it no longer pops like a drone; its timeline also gives it the kill slow-motion beat (fx.death).
		var otl := DeathTimeline.new(true, 1, s.death_tier, "rupture", true)
		s.set_meta("death_timeline", otl)
		s.set_meta("death_split", T + otl.cut)
		fx.later(T + otl.cut, func l_break_up() -> void: _break_up_when_ready(fx, s, "rupture", s.fac.damage_glow, T + otl.cut + 2.5))
		BEATS.cause_cues(fx, s, cause, T, otl.cut)
		return otl.end
	# Explicit burn-outs retain their cold hulk. Ordinary kills always break up.
	var hulk := cause == "dark" or cause == "hulk"
	s.set_meta("death_hulk", hulk)
	if hulk:
		s.set_meta("death_split", T + 0.72)
		fx.later(T + 0.72, func l_hulk() -> void: _hulk(fx, s))
		return 1.32
	var timeline := DeathTimeline.new(s.death_big, int(s.get_meta("death_cut_count", 2)), s.death_tier, cause, false, _sunward_tear(s))
	s.set_meta("death_timeline", timeline)
	s.set_meta("death_split", T + timeline.cut)
	var inherited := Vector3.ZERO
	if "_vel" in s.root: inherited = s.root.get("_vel")
	s.set_meta("death_velocity", inherited)
	if cause == "cut" and (s.death_big or _small_open_bay(s)) and s.faction != "chorus":
		if not _uses_label_split(s):
			_lance_recut(fx, s)
		else:
			_remember_lance(fx, s)
	_prepare_death_cut(fx, s, cause)
	var job: Dictionary = s.get_meta("cut_job", {})
	if s.damage_pending():
		# The tell can start on time. Keep its exact fracture layout for the eventual geometry snapshot.
		job = _cut_layout(fx, s, cause)
		s.set_meta("death_cut_layout", job)
		var labelled := _label_layout(fx, s, cause) if _uses_label_split(s) else {}
		if not labelled.is_empty():
			job = labelled.merged({"labels": labelled})
	var seeds: PackedVector3Array = job.get("seeds", PackedVector3Array())
	var at: Vector3 = (seeds[0] + seeds[1]) * 0.5 if seeds.size() >= 2 else s.hull.core   # issue 370: the core, never the box centre
	var axis: Vector3 = (seeds[1] - seeds[0]).normalized() if seeds.size() >= 2 else Vector3.RIGHT
	# issue 1236 round 4 (Ryan, Nov 23: "we want variety"): a big strained hull breaks in two, in three, or in two and
	# then again a beat later. Only the joints that part at the death strain and tear.
	s.remove_meta("death_crack")
	s.remove_meta("death_glued_break")   # Neon's audit (PR 1902): set only by this death's layout, never carried over
	s.remove_meta("death_gap")           # Fable on 33561155: likewise
	var breakup := _pick_breakup(fx, s, cause, job)
	if job.has("labels") and breakup != "cookoff":
		# Label groups have already decided which joints open. Only cook-off is independent of piece count.
		breakup = "three" if bool(job["plan"].get("breakup", false)) else ""
	s.set_meta("death_breakup", breakup)
	var lines := _break_lines(job, _first_crack(s, job.get("plan", {})))
	if breakup in ["two", "late"]: lines = lines.slice(0, 1)
	if not lines.is_empty():
		at = lines[0][0]
		axis = lines[0][1]
	var melt := melting(s)
	if s.death_big and fx.death_story and not melt:
		_strain_begin(fx, s, T, timeline, seeds, lines)
	match str(dstyle(s).get("style", "")):
		"peel": _peel(fx, s, T, timeline)
		"drumbeat": _drumbeat(fx, s, T, timeline)
		"patch": _patch_tear(fx, s, T, timeline)
		"melt": _melt_glow(fx, s, T, timeline)
	if melt and boom_style(s) == "drumbeat": _drumbeat(fx, s, T, timeline)   # the magazines cook off under the acid
		# "arc" strikes from _break_up_inner, once the wreck really exists (a cold cut can split late: Artoo on 1399)
	if s.death_big and not melt:
		_tell(fx, s, T, timeline, cause, seeds, lines)
	var hit: Dictionary = s.hull.ray(at + Vector3.UP * s.hull.L, Vector3.DOWN) if s.death_big else _small_hit(fx, s)
	if _pilot_surface_death(s): hit = _death_contact(fx, s, at, Vector3.UP)
	if not hit.is_empty():
		var lp: Vector3 = hit["p"]
		var ln: Vector3 = hit["n"]
		s.set_meta("death_tear", [lp, ln])
		fx.later(T + timeline.vent, func l_split_vent() -> void: _split_vent(fx, s, lp, ln))
	fx.later(T + timeline.cut, func l_break_up() -> void: _break_up_when_ready(fx, s, cause, tint, T + timeline.end))
	BEATS.on_death(fx, s, cause, T, timeline.cut)
	return timeline.end


# Issue 463: all small-death starts are real surface points, including a wing formation's gaps.
static func _small_hit(fx, s) -> Dictionary:
	var last: Array = s.get_meta("last_hit", [])
	if last.size() >= 3 and fx.now - float(last[2]) < 2.0:
		var dir: Vector3 = (last[1] as Vector3).normalized()
		var hit: Dictionary = s.hull.ray((last[0] as Vector3) - dir * s.hull.L, dir)
		if not hit.is_empty(): return hit
	return s.hull.surface_sample(-1, 2.0, "death")


# A defense station is terrain, not a rules unit. Its terminal beat uses
# authored contact triangles on the actual board prop and the same FX layers.
static func station_fall(fx, station: Node3D, faction: String) -> void:
	if not is_instance_valid(station) or station.has_meta("fx_station_fallen"): return
	station.set_meta("fx_station_fallen", true)
	var sites := FRAGMENTS.station_sites(station, 3)
	for mi in [station] + station.find_children("*", "MeshInstance3D", true, false):
		if not mi is MeshInstance3D or mi.mesh == null: continue
		# The node keeps its own ref to each dark copy. When a surface override holds the only ref, Godot frees the
		# material before the instance on node delete and the dummy renderer logs "material is null" (issue 3171).
		var dark: Array[Material] = []
		for j in mi.mesh.get_surface_count():
			var active := (mi as MeshInstance3D).get_active_material(j)
			if active == null: continue
			var mat := active.duplicate() as Material
			_wreck_power_off(mat)
			mi.set_surface_override_material(j, mat)
			dark.append(mat)
		mi.set_meta("fx_station_dark", dark)
		if mi.material_override != null: mi.material_override = null
	var amount := FLOOK_W.smoke(faction)
	var core = load("res://fx/layers/core.gd")
	var tint := FLOOK_W.core(faction)
	for j in sites.size():
		var site := sites[j]
		var p: Vector3 = site.p
		var n: Vector3 = site.n
		var at: float = fx.now + 0.22 * j
		var beat := 1.0 if j == 0 else 0.36
		var soft: bool = fx.reduce_flashing or not fx.flash_ok(at, p, 6.0 * beat, core.death_pixels("capital") * beat, 0.20, j == 0)
		core.death_body(fx, null, p, n, at, "capital", soft, null, beat, 0.46, faction, true)
		DAMAGE_PLUME.puff(fx, faction, p, n, at + 0.12, 8.0 * beat, 1.6, amount, n * 1.4)
		fx.light(p, at, 0.20, 3.0 * beat, tint, 3 if soft else 0)
		for k in 4:
			var v: Vector3 = fx.rcone(n, 0.65) * (1.0 + k * 0.45)
			DEBRIS.shed(fx, faction, p, at, 2.8, v, 0.34, 0.5, 3.0, 0.4, site.finish.duplicate())


static func _wing_death(fx, s) -> float:
	var hit := _small_hit(fx, s)
	s.stop_dead_drive(fx)
	s.set_meta("death_split", fx.now)
	if not hit.is_empty():
		var p: Vector3 = s.to_world(hit["p"])
		if s.faction == "chorus":
			# Stage 2 vacuum flash-freeze rupture pop and chitin flecks (no legacy sprite puff).
			var L: float = s.hull.L
			DEATH_VFX.emit_chorus_rupture(fx, s, p, Vector3.UP, fx.now, maxf(L * 0.48, 0.8), 0.58, Vector3.ZERO, null, s.xf())
			for j in 2:
				BEATS.debris(fx, s, p, fx.now, 1.2, fx.rdir() * L * 0.8, L * 0.04, 0.0)
		elif not melting(s):
			# Birth on the next FX step so the first rendered frame can see the core.
			fx.later(fx.now + 0.000001, _wing_flash.bind(fx, s, p, s.xf()))
			BEATS.corkscrew(fx, s, p, s.xf())
	_hide_ship(fx, s)
	return 1.0 / 60.0


static func _wing_flash(fx, s, p: Vector3, frame: Transform3D) -> void:
	var soft: bool = fx.reduce_flashing or not fx.flash_at(p, fx.now, 28.0 * STAGING_UNITS_PER_PIXEL, 28.0, 1.0 / 60.0)
	if not melting(s):
		load("res://fx/layers/core.gd").death_body(fx, s, p, Vector3.UP, fx.now, "wing", soft, frame, 1.0, 0.16)


# Samples leave the spinning hit point in world space. Each new normal turns with the hull, curling the trail.
# Flame ends before 0.70 s from the hit; the final samples are dark gas. No trail pulse bypasses the flash counter.
static func _death_pose(s, motion: Transform3D) -> Transform3D:
	# The meshes already carry the death motion. Apply it once to the saved analysis frame, not through s.xf().
	return s.root.global_transform * motion * s.get_meta("death_hull_motion", Transform3D.IDENTITY)


static func rupture_pose(s) -> Transform3D:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden"):
		return Transform3D(Basis.IDENTITY, Vector3.INF)
	return _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY)) if s.has_meta("death_hull_motion") else s.xf()


static func _rupture_anchor(s) -> Dictionary:
	var kill: Dictionary = s.get_meta("death_kill", {})
	var contact: Variant = kill.get("contact")
	var point := Vector3.INF
	if contact is Vector3:
		point = contact
	var last: Array = s.get_meta("last_hit", [])
	if not point.is_finite():
		var hit: Dictionary = s.get_meta("rupture_contact", {})
		if not hit.is_empty():
			var hit_sac := int(hit.get("sac", -1))
			if hit_sac >= 0:
				return s.hull.flank_contact(hit_sac)
			return hit
		point = last[0] if not last.is_empty() else s.hull.c
	var sac: int = s.hull.flank_contact_near(point)
	if sac >= 0:
		return s.hull.flank_contact(sac)
	var away: Vector3 = point - s.hull.c
	if away.is_zero_approx():
		var breach: Dictionary = s._anchor(-1, "a")
		if not breach.is_empty():
			return breach
		away = Vector3(0, 0, float(s.hull.stb_z))
	return s.hull.surface(point, away)


static func _rupture_miss(fx) -> void:
	fx.stats["rupture_anchor_miss"] = int(fx.stats.get("rupture_anchor_miss", 0)) + 1


static func _small_trail(fx, s, age: float, motion: Transform3D) -> void:
	if fx.quality == "low" or age >= 0.70 or age < float(s.get_meta("death_trail_next", 0.10)) or melting(s): return
	if s.faction == "glasswrights": return
	s.set_meta("death_trail_next", age + 0.10)
	var site: Array = s.get_meta("death_tear", [])
	if site.size() != 2: return
	var pose := _death_pose(s, motion)
	var p: Vector3 = pose * (site[0] as Vector3)
	var n: Vector3 = (pose.basis * (site[1] as Vector3)).normalized()
	var vel: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) + n * s.hull.L * 0.35
	gas_puff(fx, s, p, n, fx.now, s.hull.L * 0.36, 0.50, vel, pose)


const DEATH_LIGHTS_APPLY := "EMISSION *= (1.0 - fx_soot) * clamp(fx_power, 0.0, 1.0)"
const DEATH_GLASS_PIGMENT := """if (death_glass_pigment && !fx_back_face) {
	// The pane dye is baked into the hull's emission colour and mask. As the powered light goes out,
	// keep that hue in the reflected light instead. Neutral pearl and white lights are not stained.
	vec3 dye = EMISSION / max(hull_emission_energy, 0.0001);
	float peak = max(dye.r, max(dye.g, dye.b));
	float chroma = peak - min(dye.r, min(dye.g, dye.b));
	float pane = smoothstep(0.025, 0.14, chroma) * smoothstep(0.24, 0.64, chroma / max(peak, 0.001));
	float stain = pane * (1.0 - clamp(fx_power, 0.0, 1.0));
	vec3 pigment = dye / max(peak, 0.001);
	float value = clamp(max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b)), 0.30, 0.64);
	ALBEDO = mix(ALBEDO, pigment * value, stain * 0.94);
	ROUGHNESS = mix(ROUGHNESS, min(ROUGHNESS, 0.19), stain);
	CLEARCOAT = max(CLEARCOAT, stain * 0.52);
	CLEARCOAT_ROUGHNESS = mix(CLEARCOAT_ROUGHNESS, 0.14, stain);
}
"""


# Refs #2533. Use the baked pane colours as a mask for the fracture texture and the real pane rims.
# Both are on the intact surface, never drawn across a gap or copied to a cut face.
const GLASS_CRACK := "res://fx/atlases/layer_pilots/glass_crack.svg"
const GLASS_WEB_FN := """
uniform vec2 glass_web_span;
uniform float glass_web_gain = 1.0;
uniform vec3 glass_web_hit;
uniform float glass_web_time;
uniform float glass_web_reach;
uniform sampler2D glass_crack : hint_default_black, repeat_enable, filter_linear_mipmap;

float glass_pane_weight(vec3 dye) {
	float peak = max(dye.r, max(dye.g, dye.b));
	float chroma = peak - min(dye.r, min(dye.g, dye.b));
	return smoothstep(0.025, 0.14, chroma) * smoothstep(0.24, 0.64, chroma / max(peak, 0.001));
}

float glass_pane_border(vec2 uv, vec2 d, vec2 dx, vec2 dy) {
	float a = glass_pane_weight(textureGrad(hull_emission, uv + vec2(d.x, 0.0), dx, dy).rgb);
	float b = glass_pane_weight(textureGrad(hull_emission, uv - vec2(d.x, 0.0), dx, dy).rgb);
	float c = glass_pane_weight(textureGrad(hull_emission, uv + vec2(0.0, d.y), dx, dy).rgb);
	float e = glass_pane_weight(textureGrad(hull_emission, uv - vec2(0.0, d.y), dx, dy).rgb);
	return min(min(a, b), min(c, e));
}
"""
const GLASS_WEB_APPLY := """
	if (glass_web_span.y > 0.0) {
		vec2 dx = dFdx(UV);
		vec2 dy = dFdy(UV);
		vec3 p = (fx_hull_p - vec3(glass_web_span.x, 0.0, 0.0)) / glass_web_span.y;
		vec3 dye = textureGrad(hull_emission, UV, dx, dy).rgb;
		float pane = glass_pane_weight(dye);
		if (pane > 0.02 && !fx_back_face) {
			vec2 texel = 1.0 / vec2(textureSize(hull_emission, 0));
			vec2 d = max(texel * 3.0, (abs(dx) + abs(dy)) * 2.5);
			float edge = pane * (1.0 - smoothstep(0.20, 0.86, glass_pane_border(UV, d, dx, dy)));
			// Read both the crown and the flanks without stretching the artwork over the curve.
			float flank = smoothstep(0.24, 0.78, abs(normalize(fx_hull_n).z));
			float crown_crack = texture(glass_crack, p.xz * vec2(5.0, 6.8)).r;
			float side_crack = texture(glass_crack, p.xy * vec2(5.0, 7.5) + vec2(0.31, 0.03)).r;
			float prong = pane * mix(crown_crack, side_crack, flank);
			// The first pane catches half a second before break. The front crosses the hull
			// while seams it has passed stay visible at lower gain.
			vec3 delta = (fx_hull_p - glass_web_hit) / glass_web_span.y;
			float walk = length(delta * vec3(1.0, 1.5, 1.4)) / max(glass_web_reach, 0.001);
			float sweep = death_age - (glass_web_time - 0.53 + clamp(walk * 1.12, 0.0, 1.0) * 0.40);
			float reveal = smoothstep(0.0, 0.07, sweep);
			float catch_light = 1.0 - smoothstep(0.02, 0.16, abs(sweep - 0.06));
			vec3 tint = mix(vec3(0.68, 0.86, 1.0), normalize(dye + vec3(0.001)), 0.28);
			float seam = max(edge * 0.44, prong * 1.65);
			EMISSION += tint * seam * reveal * (0.70 + 0.55 * catch_light) * glass_web_gain;
		}
	}
"""


# Death-only variation of the existing surface adapter. No R80 surface state changes.
# The running lights go out band by band: death_axis and death_span pick the direction (a cruiser bow to stern, a
# capital deck by deck from the top), death_steps holds (bands, delay per band, fade).
static func power_material(mat: ShaderMaterial, strain := false) -> ShaderMaterial:
	var code: String = mat.shader.code
	# The power-down beat starts at full light, even when its mesh still holds a live flicker or hit brownout.
	code = SH.patch(code, " * fx_flick;", ";")
	code = SH.patch(code, "uniform float fx_power = 1.0;", "uniform float fx_power = 1.0;\nuniform float death_age = 0.0;\nuniform float death_start = 0.0;\nuniform vec2 death_span = vec2(0.0, 1.0);\nuniform vec3 death_axis = vec3(1.0, 0.0, 0.0);\nuniform vec3 death_steps = vec3(3.0, 0.055, 0.18);\nuniform float death_hold = 0.0;" + (SH.STRAIN_FN if strain else ""))
	if strain:
		# Issue 1077 (prototype): the plating along the break lines bulges as the hull strains (death_age is the shader's
		# clock here, the same instant as the tear overlay's scene_t); fx_hull_p stays the unmoved point for the wounds.
		code = HULL._inject(code, "vertex", "", "\nVERTEX += inverse(mat3(fx_hull_frame)) * fx_strain_offset(fx_hull_p, normalize(mat3(fx_hull_frame) * NORMAL), death_age);\n")
	var band := "floor(clamp((dot(fx_hull_p, death_axis) - death_span.x) / death_span.y, 0.0, 0.999) * death_steps.x) * death_steps.y"
	# issue 1586 (Neon on PR 1666): death_hold hands the lights to fx_power (the Navy blackout) while death_age keeps
	# running the plating strain
	if code.contains("uniform float hull_emission_energy") and code.contains(DEATH_LIGHTS_APPLY):
		code = code.replace("uniform float death_age", "uniform bool death_glass_pigment = false;\nuniform float death_age")
		code = code.replace(DEATH_LIGHTS_APPLY, DEATH_GLASS_PIGMENT + DEATH_LIGHTS_APPLY)
		code = SH.patch(code, "void fragment() {", GLASS_WEB_FN + "\nvoid fragment() {")
		code = HULL._inject(code, "fragment", "", GLASS_WEB_APPLY)
	code = SH.patch(code, "clamp(fx_power, 0.0, 1.0)", "mix(1.0 - smoothstep(" + band + ", " + band + " + death_steps.z, death_age), clamp(fx_power, 0.0, 1.0), death_hold)")
	mat.shader = HULL.shared_shader(code, "death power down " + str(code.hash()))
	return mat


# Issue 616 (R118): the power-down materials (one damage material per hull surface, about 0.7 ms each on A16) were all
# built on the kill frame, 11 to 12 ms of it. The kill frame now builds them for POWER_BUDGET of main-thread time and
# the rest follow on the next fx steps, the same budget-and-carry-on pattern as the piece build (issue
# 600). The poses (the shudder and the spin) are all taken on the kill frame. A surface still waiting keeps its live
# material for a frame or two, while the first band's 0.15 s fade has barely begun; _update_dying sets death_age on each
# new material before it is drawn, so it starts at the same point of the fade it would have reached.
const POWER_BUDGET := 4000   # microseconds a frame; a tuning value
# Issue 1237 (Neon F7.3): POWER_BUDGET is one budget for the frame, shared by every dying ship (three capitals killed
# together spent 4 ms each, 12 ms in one frame). A ship whose turn finds the frame's budget spent waits for the next step;
# its live materials stay a frame longer, the same carry-on as before. Unchanged for a single death.
static func _power_left(fx) -> int:
	var frame: int = fx.step_count
	if int(fx.dstate.get("power_frame", -1)) != frame:
		fx.dstate["power_frame"] = frame
		fx.dstate["power_spent"] = 0
	# Issue 4171: and one share of the frame's main-thread work (fx.gd work_left). Waiting wound installs and wreck pieces
	# run after this, so their slice is kept back for them.
	return mini(POWER_BUDGET - int(fx.dstate["power_spent"]), fx.work_left(fx.LIVE_MESH_BUDGET if fx.mesh_waiting() else 0))


static func _power_spend(fx, us: int) -> void:
	_power_left(fx)
	fx.dstate["power_spent"] = int(fx.dstate["power_spent"]) + us
	fx.work_done(us)


static func _power_down(fx, s) -> void:
	var mats: Array = []
	var poses: Array = []
	var queue: Array = []
	var inv: Transform3D = s.root.global_transform.affine_inverse()
	for mesh in s.meshes:
		if not is_instance_valid(mesh): continue   # a ship part freed under a live ship (1204 bot runs)
		var mi := mesh as MeshInstance3D
		if not is_instance_valid(mi) or mi.mesh == null or not mi.is_inside_tree(): continue
		var pose: Transform3D = inv * mi.global_transform
		poses.append({"mi": mi, "pose": pose})
		queue.append({"mi": mi, "pose": pose, "prepared": []})
	s.set_meta("death_power", mats)
	if s.has_meta("death_power_sent"): s.remove_meta("death_power_sent")
	s.set_meta("death_poses", poses)
	s.set_meta("death_power_queue", queue)
	s.set_meta("death_power_cache", {})
	s.set_meta("death_power_seen", {})
	s._reacting = false
	# issue 1239 (F2.3): a shield failure still playing (the volley that broke the shield also killed the ship) runs to
	# its end on the dying hull instead of vanishing on the kill frame; any other shield glow goes now
	s._shield_until = minf(s._shield_until, s._brk_until) if fx.now < s._brk_until else -1.0
	_power_down_step(fx, s, POWER_BUDGET)


# Build power-down materials from the queue for up to budget microseconds (a negative budget: all of them), then hand
# the rest to the next fx step. A mesh gets its materials all at once when its last surface is built.
static func _power_down_step(fx, s, budget: int) -> void:
	if not s.has_meta("death_power_queue"): return
	if s.has_meta("death_hidden") or not is_instance_valid(s.root) or fx.ships.get(s.id) != s:
		s.remove_meta("death_power_queue")
		if s.has_meta("death_power_cache"): s.remove_meta("death_power_cache")
		if s.has_meta("death_power_seen"): s.remove_meta("death_power_seen")
		return
	if budget >= 0:
		budget = mini(budget, _power_left(fx))
		if budget <= 0:
			fx.later(fx.now + 0.000001, func l_power_down_wait() -> void: _power_down_step(fx, s, POWER_BUDGET))
			return
	var t0 := Time.get_ticks_usec()
	var queue: Array = s.get_meta("death_power_queue")
	var mats: Array = s.get_meta("death_power") if s.has_meta("death_power") else []
	var seen_mats: Dictionary = s.get_meta("death_power_seen") if s.has_meta("death_power_seen") else {}
	while not queue.is_empty():
		var q: Dictionary = queue[0]
		var mi := q["mi"] as MeshInstance3D
		if not is_instance_valid(mi) or mi.mesh == null or (mi.has_meta("fx_sealed_interior") and not mi.visible):
			queue.pop_front()
			continue
		var prepared: Array = q["prepared"]
		var i: int = prepared.size()
		if i < mi.mesh.get_surface_count():
			var inside: bool = s.hull.authored and HULL.interior_material(mi.mesh.surface_get_material(i))
			var mat := _power_surface(fx, s, mi, i, q["pose"])
			prepared.append(mat)
			if not inside and mat != null:
				var mid := mat.get_instance_id()
				if not seen_mats.has(mid):
					seen_mats[mid] = true
					mats.append(mat)
		if prepared.size() >= mi.mesh.get_surface_count():
			var t_set := Time.get_ticks_usec()
			mi.material_override = null
			for k in prepared.size(): mi.set_surface_override_material(k, prepared[k])
			fx.pend("power:assign", t_set)
			queue.pop_front()
		if budget >= 0 and Time.get_ticks_usec() - t0 > budget: break
	var prev_max := int(s.get_meta("death_power_max_usec")) if s.has_meta("death_power_max_usec") else 0
	s.set_meta("death_power_max_usec", maxi(prev_max, Time.get_ticks_usec() - t0))
	if budget >= 0:
		_power_spend(fx, Time.get_ticks_usec() - t0)
	fx.pend("power_down", t0)
	if queue.is_empty():
		s.remove_meta("death_power_queue")
		if s.has_meta("death_power_cache"): s.remove_meta("death_power_cache")
		if s.has_meta("death_power_seen"): s.remove_meta("death_power_seen")
		var key := PILOT.death_key(s)
		if not key.is_empty() and s.death_big and not melting(s):
			fx.later(fx.now + 0.000001, _prep_pilot_scrap.bind(fx, s, key))
	else:
		# the next fx step, however slow the effect clock runs (a hit pause): a step always moves it on a little
		fx.later(fx.now + 0.000001, func l_power_down_step() -> void: _power_down_step(fx, s, POWER_BUDGET))


# In manual-clock stepping (tests and fixed-step captures), simulated time can outpace real
# wall time on WorkerThreadPool; join a still-running scrap worker this many simulated seconds
# before death_split so budgeted finalization completes ahead of breakup. Live combat never
# waits for the worker, at breakup either: _consume_scrap takes what is painted and falls back for the rest (issue 4171).
const SCRAP_JOIN_LEAD := 0.50


static func _prep_pilot_scrap(fx, s, key: String) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s:
		PILOT.cancel_scrap(fx, s)
		return
	var t0 := Time.get_ticks_usec()
	var due: float = float(s.get_meta("death_split", INF))
	var join_worker: bool = bool(fx.manual) and fx.now >= due - SCRAP_JOIN_LEAD
	var done := PILOT.prepare_scrap_async(fx, s, key, t0 + _power_left(fx), join_worker)
	_power_spend(fx, Time.get_ticks_usec() - t0)
	fx.pend("pilot_scrap_paint", t0)
	if not done: fx.later(fx.now + 0.000001, _prep_pilot_scrap.bind(fx, s, key))


# One surface's power-down material (an inside surface of an authored hull: a dark copy of its own material).
static func _power_surface(fx, s, mi: MeshInstance3D, i: int, pose: Transform3D) -> Material:
	var source: Material = mi.get_active_material(i)
	if s.hull.authored and HULL.interior_material(mi.mesh.surface_get_material(i)):
		return fx.dark_interior(source)
	# Issue 4109 (Wave 6A): reuse power-down materials across surfaces on the same ship sharing (source, pose).
	var cache: Dictionary = s.get_meta("death_power_cache") if s.has_meta("death_power_cache") else {}
	var src_id: int = source.get_instance_id() if source != null else 0
	var cache_key := [src_id, pose]
	if cache.has(cache_key):
		return cache[cache_key]
	# Issue 3009: the first kill's power-down cost 18 ms on the PC (Dec 5 bench) and later kills 2 to 3 ms, and the cloud
	# fixture does not show it. These sub-sections (inside "power_down") name the part in the PC trace: the template
	# (built under the load cover by prepare_battle_hulls; "power:template_late" if a kill had to build one) and the copy.
	var t0 := Time.get_ticks_usec()
	var built: int = fx._power_templates.size()
	var template: ShaderMaterial = fx.hull_damage_template(source, s.hull.L, s.faction == "chorus", true)
	t0 = fx.pend("power:template_late" if fx._power_templates.size() != built else "power:template", t0)
	var mat: ShaderMaterial
	if source is ShaderMaterial and source.has_meta("fx_hull_source"):
		var dkey := [mi.get_instance_id(), i]
		var dentry: Array = s._damage_surfaces.get(dkey, [])
		if dentry.size() >= 2 and dentry[1] == source:
			# Already a private per-ship damage material owned solely by this dying ship: switch shader in place.
			s._damage_surfaces.erase(dkey)
			mat = source
		else:
			mat = source.duplicate()
		mat.shader = template.shader
	else:
		mat = template.duplicate()
		HULL.set_damage_pose(mat, pose, {})
	fx.pend("power:copy", t0)
	if _glass_shard_death(s):
		mat.set_shader_parameter("death_glass_pigment", true)
	var box: AABB = s.hull.box
	if s.has_meta("glass_tell_origin"):
		mat.set_shader_parameter("glass_web_span", Vector2(box.position.x, maxf(box.size.x, 0.01)))
		var gtex: Texture2D = fx.dstate.get("glass_crack_tex") as Texture2D
		if gtex == null and ResourceLoader.exists(GLASS_CRACK, "Texture2D"):
			gtex = load(GLASS_CRACK) as Texture2D
			fx.dstate["glass_crack_tex"] = gtex
		if gtex != null:
			mat.set_shader_parameter("glass_crack", gtex)
		mat.set_shader_parameter("glass_web_gain", 0.55 if fx.reduce_flashing else 1.0)
		var origin: Vector3 = s.get_meta("glass_tell_origin")
		var far := (origin - box.position).abs().max((box.end - origin).abs()) * Vector3(1.0, 1.5, 1.4)
		mat.set_shader_parameter("glass_web_hit", origin)
		mat.set_shader_parameter("glass_web_reach", far.length() / maxf(box.size.x, 0.01))
		var tl: DeathTimeline = s.get_meta("death_timeline") if s.has_meta("death_timeline") else DeathTimeline.new(true, 1, s.death_tier)
		mat.set_shader_parameter("glass_web_time", tl.cut)
	if s.death_tier == "capital":
		# deck by deck, top to bottom
		mat.set_shader_parameter("death_axis", Vector3.DOWN)
		mat.set_shader_parameter("death_span", Vector2(-(box.position.y + box.size.y), maxf(box.size.y, 0.01)))
		mat.set_shader_parameter("death_steps", Vector3(5.0, 0.12, 0.15))
	elif s.death_tier == "cruiser":
		# bow (+X) to stern
		mat.set_shader_parameter("death_axis", Vector3.LEFT)
		mat.set_shader_parameter("death_span", Vector2(-(box.position.x + box.size.x), maxf(box.size.x, 0.01)))
		mat.set_shader_parameter("death_steps", Vector3(4.0, 0.06, 0.12))
	else:
		mat.set_shader_parameter("death_span", Vector2(box.position.x, s.hull.L))
		mat.set_shader_parameter("death_steps", Vector3(1.0, 0.0, 0.001))
		mat.set_shader_parameter("death_age", 1.0)
		mat.set_shader_parameter("fx_power", 0.0)
	# issue 1077 (prototype): after the tier's own lights-out bands, never between them and their else (Fable on PR 1171)
	if s.death_big and s.has_meta("death_strain"):
		_strain_uniforms(mat, s.get_meta("death_strain"), 0.0)
	cache[cache_key] = mat
	if not s.has_meta("death_power_cache"):
		s.set_meta("death_power_cache", cache)
	return mat


static func _split_vent(fx, s, lp: Vector3, ln: Vector3) -> void:
	if not is_instance_valid(s.root) or fx.ships.get(s.id) != s or s.has_meta("death_hidden") or fx.quality == "low": return
	if s.death_big or melting(s): return   # Big hulls vent after the open split. R398 melt never vents.
	# Issue 354: the gas root is the real plating, found the same way as the braking puffs since PR 327: cast from
	# outside, a further L along the tear normal, back toward the hull. A ray that misses has no plating behind it, so
	# skip the vent rather than float it beside the ship.
	var hit: Dictionary = s.hull.contact_surface(lp, ln) if _pilot_surface_death(s) else s.hull.ray(lp + ln * s.hull.L, -ln)
	if hit.is_empty(): return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var p: Vector3 = pose * (hit["p"] as Vector3)
	var n: Vector3 = (pose.basis * (hit["n"] as Vector3)).normalized()
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	s.set_meta("death_vent_style", "glass_edge_light" if s.faction == "glasswrights" else "directional_jet")
	var ignited: bool = fx.flash_at(p, fx.now, s.hull.L * 0.55, 44.0, 0.10)
	if ignited:
		load("res://fx/layers/core.gd").death_body(fx, s, p, n, fx.now, s.death_tier, false, pose, 0.30, 0.20)
		fx.light(p, fx.now, 0.10, 4.5, dcol(s, "light", FLOOK_W.core(s.faction)), 0)
	gas_puff(fx, s, p, n, fx.now, s.hull.L * 0.52, 0.62, inherited, pose)


static func _capital_lean(s) -> Vector3:
	var r := RandomNumberGenerator.new()
	r.seed = hash([s.get_meta("death_picture_seed"), "lean"])
	var kill: Dictionary = s.get_meta("death_kill", {})
	var last: Array = s.get_meta("last_hit", [])
	var side := Vector2.ZERO
	for p in [kill.get("contact"), last.front() if not last.is_empty() else null]:
		if p is Vector3 and (p as Vector3).is_finite():
			var off: Vector3 = p - s.hull.c
			side = Vector2(off.x / maxf(s.hull.L, 0.001), off.z / maxf(s.hull.W, 0.001))
			if side.length_squared() > 0.000004: break
			side = Vector2.ZERO
	side = side.normalized() if side != Vector2.ZERO else Vector2.from_angle(r.randf_range(0.0, TAU))
	# Bow is +X. X roll and Z pitch put the top of the hull away from the contact in hull space.
	return Vector3(-side.y * deg_to_rad(10.0) * r.randf_range(0.48, 1.0), 0.0,
		side.x * deg_to_rad(5.0) * r.randf_range(0.48, 1.0))


static func _update_dying(fx, s) -> void:
	if not s.dead or s.has_meta("death_hidden") or not s.has_meta("death_start") or not is_instance_valid(s.root): return
	var age: float = maxf(fx.now - float(s.get_meta("death_start")), 0.0)
	var mats: Array = s.get_meta("death_power", [])
	# issue 1586: a Navy hull keeps every light on through its tell, then all die on one frame (a tripped breaker)
	var black_at: float = float(s.get_meta("death_blackout_at", -1.0))
	# Issue 4171: a uniform is sent when it changes. A small hull's two never do, and a big hull's lights are out for good a
	# third of a second in; only its strain clock (death_age) keeps running. `sent` holds [lights, strain clock, held] per material.
	var sent: PackedFloat64Array = s.get_meta("death_power_sent") if s.has_meta("death_power_sent") else PackedFloat64Array()
	var known := sent.size() / 3
	if known > mats.size():   # a new list of materials
		known = 0
	sent.resize(mats.size() * 3)
	for i in mats.size():
		var mat := mats[i] as ShaderMaterial
		var fresh := i >= known
		var power := 0.0
		if black_at >= 0.0:
			power = 1.0 if fx.now < black_at else 0.0
			if fresh or sent[i * 3 + 2] != 1.0:
				sent[i * 3 + 2] = 1.0
				mat.set_shader_parameter("death_hold", 1.0)
		elif s.death_big:
			var delay := float(i % 3) * 0.055
			power = 1.0 - smoothstep(delay, delay + 0.18, age)
		var strain := age if black_at >= 0.0 or s.death_big else 1.0
		if fresh or sent[i * 3] != power:
			sent[i * 3] = power
			mat.set_shader_parameter("fx_power", power)
		if fresh or sent[i * 3 + 1] != strain:
			sent[i * 3 + 1] = strain
			mat.set_shader_parameter("death_age", strain)
	s.set_meta("death_power_sent", sent)
	if bool(s.get_meta("death_organic", false)):
		if fx.now >= float(s.get_meta("death_spore_next", INF)):
			# Issue 1238: a big Chorus hull bleeds spores faster as it nears the rupture (0.06 s apart down to 0.03 s).
			var gap := 0.06
			if s.death_big and s.has_meta("death_timeline"):
				var otl: DeathTimeline = s.get_meta("death_timeline")
				gap = lerpf(0.06, 0.03, clampf(age / maxf(otl.cut, 0.01), 0.0, 1.0))
			s.set_meta("death_spore_next", fx.now + gap)
			var wet: Dictionary = s.get_meta("death_rupture", {})
			if not wet.is_empty():
				var span: float = maxf(float(s.get_meta("death_split", fx.now)) - float(s.get_meta("death_start", fx.now)), 0.01)
				var pressure := clampf(age / span, 0.0, 1.0)
				s.set_meta("death_spore_next", fx.now + lerpf(0.32, 0.13, pressure))
				var point: Dictionary = s.get_meta("death_rupture_anchor", {})
				var debris = LAYERS.mod("debris")
				if debris != null and not point.is_empty() and age <= span:
					var frame := rupture_pose(s)
					var leak: MeshInstance3D = debris.organic_jet(fx, wet, frame * (point["p"] as Vector3),
						(frame.basis * (point["n"] as Vector3)).normalized(), fx.now,
						s.hull.L * lerpf(0.042, 0.10, pressure), 0.17, "tell")
					RUPTURE.follow_hull(fx, leak, rupture_pose.bind(s))
			else:
				_legacy_organic_tell(fx, s)
		if not s.death_big:
			return
	if bool(s.get_meta("death_hulk", false)): return
	var velocity: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	var rot := Basis.IDENTITY if s.death_big else Basis.from_euler(Vector3(age * 0.65, age * 0.38, age * 0.54))
	var push := Vector3.ZERO
	var pivot: Vector3 = s.hull.c
	var capital_calm: bool = s.death_tier == "capital" and fx.reduce_motion
	match -1 if capital_calm else int(s.get_meta("death_arch", -1)):
		BEATS.ARCH_TORCH:
			# issue 1586: the over-flaring drive shoves the hull forward into an arcing spiral
			rot = Basis.from_euler(Vector3(age * 0.4, age * 2.4, age * 0.3))
			push = rot * Vector3(1, 0, 0) * s.hull.L * 0.9 * age * age
		BEATS.ARCH_ROLL:
			# a hard roll about the long axis, then a dead tumble
			rot = Basis.from_euler(Vector3(age * 3.4, age * 0.15, age * 0.12))
	if s.death_tier == "capital" and not capital_calm:
		var tl: DeathTimeline = s.get_meta("death_timeline", null)
		if tl != null:
			# List about the hull's saved frame, even if it was already banked. Hold the pose if the cut is late.
			var progress := clampf(age / maxf(tl.cut, 0.001), 0.0, 1.0)
			var strain := smoothstep(0.05, 1.0, progress)
			var base: Transform3D = s.get_meta("death_hull_motion", Transform3D.IDENTITY)
			var axes := base.basis.orthonormalized()
			var lean: Vector3 = s.get_meta("death_lean", Vector3.ZERO)
			rot *= axes * Basis.from_euler(lean * strain) * axes.inverse()
			pivot = base * pivot
			push.y -= s.hull.L * 0.018 * strain
			# Each chain blast sends a damped lurch through the hull, with no steady vibration between blasts.
			var since: float = fx.now - float(s.get_meta("death_jolt", -10.0))
			if since >= 0.0 and progress < 1.0:
				var amp: float = s.hull.L * 0.006 * strain * exp(-since / 0.18) * (1.0 - smoothstep(0.82, 1.0, progress))
				push += Vector3(sin(since * 19.0), sin(since * 24.0) * 0.5, sin(since * 21.0)) * amp
	var motion := Transform3D(rot, s.root.global_basis.inverse() * velocity * age + pivot - rot * pivot + push)
	s.set_meta("death_motion", motion)
	if not s.death_big: _small_trail(fx, s, age, motion)
	for pose in s.get_meta("death_poses", []):
		var mi := pose["mi"] as Node3D
		if is_instance_valid(mi) and mi.is_inside_tree():
			mi.global_transform = s.root.global_transform * motion * (pose["pose"] as Transform3D)
	if s.has_meta("death_exact_tell"):
		var job: Dictionary = s.get_meta("cut_job", {})
		if s.cut_matches_damage(job): _show_exact_tell(fx, s, job)
		var tell := s.get_meta("death_tell_mesh", null) as MeshInstance3D if s.has_meta("death_tell_mesh") else null
		if is_instance_valid(tell): tell.global_transform = _death_pose(s, motion)


static func _legacy_organic_tell(fx, s) -> void:
	var point: Dictionary = s.hull.random_sample(-1, 2.0)
	if point.is_empty(): return
	# Issue 3887 (RULEBOOK 6.9a): the leak is the authored Chorus ichor vent on the hide (was a pooled mist sprite).
	DEATH_VFX.emit_chorus_ichor(fx, s, s.to_world(point.p), s.dir_world(point.n), fx.now, s.hull.L * 0.13, 0.84,
		s.get_meta("death_velocity", Vector3.ZERO), null, s.xf())
	fx.rng.randf()   # the old sprite's seed


# Never join an unfinished worker on the split frame. If the base cut is ready, finish its attachment when the split is
# due. Use a built previous cut only if it has the same damage. Otherwise the hull holds its tell: issue 1232, a capital
# killed before its first cut was ready (A16's cut ran 5.4 s on the PC against a 2.67 s death) popped with no pieces.
# The cold cut has a wall clock limit, even on a stalled worker (cold_kill_check.gd).
static var cold_cut_wall := 5.0   # a tuning value; fx/test/kill_slowmo_check.gd lowers it to test the pop

# Issue 3723: I15_11 had finished cutting and fitting its collider points
# when the five-second timeout threw the result away during mesh creation.
# A slower headless replay also reached the wall while sealing those
# pieces. Give only already partitioned pieces a bounded finish window.
# Polling never restarts the clock.
const PUBLICATION_GRACE := 2.0


static func _cut_wall_open(waited: float, cut: CutWork, job: Dictionary) -> bool:
	if waited < cold_cut_wall:
		return true
	if waited >= cold_cut_wall + PUBLICATION_GRACE:
		return false
	if cut != null:
		return cut.stage() in ["seal", "piece hulls and sites", "piece meshes"] or cut.base_ready()
	return (job.get("partitioned", false) or not job.get("prepared_meshes", []).is_empty()) and not job.get("built", false)


static func cut_wait_stage(s) -> String:
	if s.damage_pending():
		return "damage rebuild"
	if s.has_meta("cut_task"):
		var cut: CutWork = s.get_meta("cut_work") if s.has_meta("cut_work") else null
		return cut.stage() if cut != null else "cut task"
	var job: Dictionary = s.get_meta("cut_job", {})
	var pieces: Variant = job.get("out")
	if job.get("built", false) and _keep_wreck_paint(s.faction) and not job.get("paint_ready", false):
		return "wreck paint"
	if pieces is Array:
		return "upload slice pieces=%d/%d next_surface=%d" % [
			(job.get("meshes", []) as Array).size(), pieces.size(), int(job.get("upload_surface", 0))]
	return "no cut result"


static func _break_up_when_ready(fx, s, cause: String, tint: Color, deadline: float) -> void:
	var t0 := Time.get_ticks_usec()
	if not is_instance_valid(s.root) or fx.ships.get(s.id) != s:
		fx.resolve_death_core(s, false)
		return
	if s.has_meta("death_hidden"):
		return
	var worker_done := finish_precompute(fx, s)
	var job: Dictionary = s.get_meta("cut_job") if s.has_meta("cut_job") else {}
	var prev: Dictionary = s.get_meta("cut_prev") if s.has_meta("cut_prev") else {}
	var paint_cap := _wreck_paint_deadline(s) if s.dead and _keep_wreck_paint(s.faction) else INF
	var pilot_paint := paint_cap < INF
	var paint_expired: bool = fx.now >= paint_cap
	var needs_paint: bool = pilot_paint and not paint_expired
	var prev_ready: bool = s.cut_matches_damage(prev) and prev.get("built", false) and (not needs_paint or prev.get("paint_ready", false))
	var current_ready: bool = worker_done and s.cut_matches_damage(job)
	var split_due: bool = fx.now >= float(s.get_meta("death_split", INF))
	if current_ready:
		if split_due and not pilot_paint and not job.get("built", false) and job.get("out") is Array:
			fx.finish_death_pieces_now(s, job)
		if job.get("built", false) and (not needs_paint or job.get("paint_ready", false)):
			if _hold_for_exact_tell(fx, s, cause, tint, deadline, job, paint_cap): return
			if not fx.take_split_turn(s, deadline):
				fx.later(fx.now + 0.000001, _break_up_when_ready.bind(fx, s, cause, tint, deadline))
				return
			if s.has_meta("cut_stale_fallback"):
				s.remove_meta("cut_stale_fallback")
			fx.pend("split:collect_cut", t0)
			_break_up(fx, s, cause, tint, job)
			return
	if prev_ready and (not worker_done or paint_expired):
		if _hold_for_exact_tell(fx, s, cause, tint, deadline, prev, paint_cap): return
		fx.discard_ship_cut(s)
		fx.pend("split:collect_cut", t0)
		_break_up(fx, s, cause, tint, prev)
		return
	var stale: Dictionary = s.get_meta("cut_stale_fallback") if s.has_meta("cut_stale_fallback") else {}
	var use_stale: bool = not prev_ready and _usable_cut_fallback(stale)
	if not job.is_empty() or s.damage_pending():
		var waited := float(Time.get_ticks_usec() - int(s.get_meta("death_wall_usec", Time.get_ticks_usec()))) / 1e6
		# Issue 4237: a cut delivered after death_split did not get the full paint-grace upload window,
		# and an actively uploading cut with no built fallback must finish on budgeted frames under the
		# cold-cut wall rather than discarding its pieces at paint_cap. Only a cut with a ready built
		# fallback or one ready by death_split whose upload stalled with zero progress releases at paint_cap.
		var cut_ready_at: float = float(job.get("cut_ready_at", -INF))
		var death_split: float = float(s.get_meta("death_split", INF))
		var upload_started: bool = not (job.get("meshes", []) as Array).is_empty() \
			or int(job.get("upload_surface", 0)) > 0 or int(job.get("material_surface", 0)) > 0
		var queued_behind: bool = not fx._piece_builds.is_empty() and fx._piece_builds[0][0] != s
		var upload_stalled: bool = use_stale or (cut_ready_at <= death_split and not upload_started and not queued_behind)
		var uploading_at_cap: bool = current_ready and paint_expired and not job.get("built", false) and job.get("out") is Array \
			and cut_ready_at <= paint_cap and upload_stalled
		var cut: CutWork = s.get_meta("cut_work") if s.has_meta("cut_work") else null
		if not uploading_at_cap and (fx.now < deadline or _cut_wall_open(waited, cut, job)):
			if current_ready:
				job["death_priority"] = true
				fx.prioritize_death_pieces(s, job)
			if fx.now >= deadline and not s.has_meta("death_cut_wait"):
				s.set_meta("death_cut_wait", fx.now)
				s.set_meta("death_cut_wait_stage", cut_wait_stage(s))
				fx.notes.append("cut wait %s" % str(s.id))
			# Once the split is due, use the first frame that sees the finished cut.
			var step := 0.000001 if worker_done or split_due else 0.05
			var next: float = minf(fx.now + step, deadline) if fx.now < deadline else fx.now + step
			fx.later(minf(next, paint_cap) if needs_paint else next, _break_up_when_ready.bind(fx, s, cause, tint, deadline))
			return
	s.set_meta("death_cut_fallback_stage", cut_wait_stage(s))
	fx.discard_ship_cut(s)
	fx.pend("split:collect_cut", t0)
	_break_up(fx, s, cause, tint, prev if prev_ready else (stale if use_stale else {}))


static func _hold_for_exact_tell(fx, s, cause: String, tint: Color, deadline: float, job: Dictionary, paint_cap: float) -> bool:
	if not s.has_meta("death_exact_tell") or fx.now >= paint_cap: return false
	var full := _show_exact_tell(fx, s, job)
	if fx.now >= full + 0.06: return false
	# A late cut still gets a short, readable warning before it installs. The normal timeline is unchanged.
	fx.later(minf(full + 0.06, paint_cap), _break_up_when_ready.bind(fx, s, cause, tint, deadline))
	return true


static func _show_exact_tell(fx, s, job: Dictionary) -> float:
	var pieces: Variant = job.get("out")
	if not pieces is Array or pieces.is_empty(): return -INF
	var pc0: Dictionary = pieces[0]
	var mesh := pc0.get("tell_mesh") as ArrayMesh
	if not pc0.has("tell_mesh") and pc0.has("tell_edges"):
		mesh = PILOT.seam_mesh(pc0["tell_edges"] as PackedVector3Array, pc0.get("tell_arrays", []))
		pc0.erase("tell_arrays")
		pc0["tell_mesh"] = mesh
	if mesh == null: return -INF
	var old := s.get_meta("death_tell_mesh") as MeshInstance3D if s.has_meta("death_tell_mesh") else null
	if is_instance_valid(old):
		if old.mesh == mesh: return float(old.get_meta("full"))
		old.hide()
		old.queue_free()
	var tl: DeathTimeline = s.get_meta("death_timeline")
	var start: float = s.get_meta("death_start")
	var opening := maxf(fx.now, start + tl.tear_open)
	var full := maxf(opening + 0.30, start + tl.tear_full)
	var grow: Array = s.get_meta("death_grow")
	var m := PILOT.tell_material(fx)
	m.set_shader_parameter("opening", Vector2(opening, full))
	m.set_shader_parameter("grow", grow[0])
	m.set_shader_parameter("half_span", grow[1])
	m.set_shader_parameter("centre", s.hull.c)
	var merid := MERIDIAN.active(s)
	# Issue 3139 r3 (Neon look 3139r2 item 5): a Meridian tell sits a little proud of stepped decks, in saturated blue.
	m.set_shader_parameter("lift", minf(s.hull.L * 0.0015, MERIDIAN.TELL_LIFT) if merid else minf(s.hull.L * 0.0006, 0.025))
	m.set_shader_parameter("lift_px", MERIDIAN.TELL_LIFT_PX if merid else 0.35)
	var rim := MERIDIAN.TELL if merid else dcol(s, "rim", Color.WHITE)
	m.set_shader_parameter("pigment", Vector3(rim.r, rim.g, rim.b))
	var tip := MERIDIAN.TIP if merid else Color(1.0, 0.46, 0.16)
	m.set_shader_parameter("tip_col", Vector3(tip.r, tip.g, tip.b))
	var node := MeshInstance3D.new()
	node.name = "SunwardCutTell"
	node.mesh = mesh
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta("full", full)
	s.root.add_child(node)
	node.global_transform = _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	s.set_meta("death_tell_mesh", node)
	# The plan tear is the on-hull fallback while there is no exact edge mesh. Do not draw both.
	for mi in s.meshes:
		if is_instance_valid(mi) and mi.material_overlay is ShaderMaterial:
			mi.material_overlay.set_shader_parameter("tear_gain", 0.0)
	return full


# ---------------------------------------------------------------- issue 462: the tell, chain blasts, the aftermath

# The direction the tear grows in (hull space, across the break plane): from the side that was hit to the far side.
# The last hit is read from fx_ship.hit_react; with none (or an old one) it grows from starboard.
static func _grow_dir(fx, s, axis: Vector3) -> Vector3:
	var h = s.hull
	var side := Vector3(0.0, 0.0, float(h.stb_z))
	var last = s.get_meta("last_hit", [])
	if last is Array and last.size() >= 3 and fx.now - float(last[2]) < 2.0:
		side = (last[0] as Vector3) - h.c
	side -= axis * side.dot(axis)
	side.y *= 0.35   # the tear runs across the beam more than over the top
	if side.length() < 1e-3: side = Vector3(0.0, 0.0, 1.0)
	return -side.normalized()


# Beat 1. A glowing tear on the hull's break line(s), growing from the hit side, white-hot at its tip and ember behind;
# chain blasts walk along it behind the tip, or a cook-off walks the length of the hull. A capital shudders.
# With no authored break line, the game uses its own cut plane (the bisector of the pieces, issue 167's fallback).
static func _tell(fx, s, T: float, tl: DeathTimeline, cause: String, seeds: PackedVector3Array, lines: Array = []) -> void:
	var h = s.hull
	var at: Vector3 = (seeds[0] + seeds[1]) * 0.5 if seeds.size() >= 2 else h.core   # opus_check_570 condition 1: the core, never the box centre
	var axis: Vector3 = (seeds[1] - seeds[0]).normalized() if seeds.size() >= 2 else Vector3.RIGHT
	if not lines.is_empty():
		# issue 484: the tear runs on the fracture plan's tilted breaks (the bite's break first)
		at = lines[0][0]
		axis = lines[0][1]
	var g := _grow_dir(fx, s, axis)
	var half: float = absf(g.y) * h.H * 0.5 + absf(g.z) * h.W * 0.5 + absf(g.x) * h.L * 0.5 + 0.05
	s.set_meta("death_grow", [g, half, at, axis])
	var m: ShaderMaterial = (fx.dstate["tear_mat"] as ShaderMaterial).duplicate() if fx.dstate.has("tear_mat") else fx.mat(SH.TEAR, 1)
	var strain: Dictionary = s.get_meta("death_strain", {})
	if not strain.is_empty() and fx.dstate.has("tear_strain_mat"):
		m = (fx.dstate["tear_strain_mat"] as ShaderMaterial).duplicate()
		_strain_uniforms(m, strain, T)
		m.set_shader_parameter("fx_hair", strain["hair"])
		m.set_shader_parameter("fx_jag", strain["jag"])
	m.set_shader_parameter("open_a", Vector2(T + tl.tear_open, T + tl.tear_full))
	m.set_shader_parameter("cut_at", at)
	m.set_shader_parameter("cut_axis", axis)
	s.remove_meta("death_line_b")
	# Fable on 33561155: a two or late breakup tears only its first joint, so the second line (and the chain blasts sent
	# to it) is drawn only when that joint parts at the death too, or on an old seed cut with no plan lines
	if seeds.size() >= 3 and (lines.is_empty() or lines.size() >= 2):
		# the second line of a capital opens a little later and finishes with the first
		var at_b: Vector3 = (seeds[1] + seeds[2]) * 0.5
		var axis_b: Vector3 = (seeds[2] - seeds[1]).normalized()
		if lines.size() >= 2:
			at_b = lines[1][0]
			axis_b = lines[1][1]
		m.set_shader_parameter("open_b", Vector2(T + tl.tear_open + 0.35, T + tl.tear_full))
		m.set_shader_parameter("cut_at_b", at_b)
		m.set_shader_parameter("cut_axis_b", axis_b)
		s.set_meta("death_line_b", [at_b, axis_b])
	m.set_shader_parameter("grow", g)
	m.set_shader_parameter("half_span", half)
	m.set_shader_parameter("width", maxf(h.L * 0.010, 0.02))
	if cause == "cut":
		m.set_shader_parameter("straight", 1.0)
	if not dstyle(s).is_empty():
		# R367: the tear and its hairlines glow in the faction's death colour, white at the running tip
		var rim := dcol(s, "rim", FLOOK_W.core(s.faction))
		var tip := FLOOK_W.core(s.faction).lerp(Color.WHITE, 0.58)
		m.set_shader_parameter("ember", Vector3(rim.r, rim.g, rim.b))
		m.set_shader_parameter("tip", Vector3(tip.r, tip.g, tip.b))
	elif cause == "cut":
		m.set_shader_parameter("ember", Vector3(1.0, 0.72, 0.45))
	# Issue 3139: the Meridian tell also traces the exact cut seams (ice blue, white-cyan tip), as Sunward's does.
	if s.faction == "sunward" or MERIDIAN.active(s):
		s.set_meta("death_exact_tell", true)
	if s.faction != "glasswrights":
		_set_death_overlays(s, m)
	if s.get_meta("death_breakup", "") == "cookoff":
		fx.later(T + COOKOFF_START, _cookoff_begin.bind(fx, s, T, tl, cause))
	else:
		_queue_chain_blasts(fx, s, T, tl, cause)
	if not strain.is_empty():
		var groans: Array = strain["groans"]
		for i in groans.size():
			fx.later(T + float(groans[i]), _groan.bind(fx, s, i))


# A ship may leave the tree before its split or rise. Detach only our overlay, not any restored paint.
static func _set_death_overlays(s, mat: ShaderMaterial) -> void:
	for mm in s.meshes:
		if not is_instance_valid(mm):
			continue
		var mi := mm as MeshInstance3D
		var local: ShaderMaterial = mat.duplicate()
		local.set_shader_parameter("frame", s.root.global_transform.affine_inverse() * mi.global_transform)
		mi.material_overlay = local
		var overlay_id := local.get_instance_id()
		var detach_overlay := func() -> void:
			var overlay := mi.material_overlay
			if overlay != null and overlay.get_instance_id() == overlay_id:
				mi.material_overlay = null
		mi.tree_exiting.connect(detach_overlay, CONNECT_ONE_SHOT)


# The fracture plan's breaks as [at, normal] lines, the bite's break first; empty for the old seed cut.
static func _break_lines(job: Dictionary, first := -1) -> Array:
	var plan: Dictionary = job.get("plan", {})
	if plan.is_empty(): return []
	var brs: Array = plan["breaks"]
	var out: Array = []
	if first < 0: first = int(plan["bite_break"])
	if first < brs.size(): out.append([brs[first]["at"], brs[first]["n"]])
	for i in brs.size():
		if i != first: out.append([brs[i]["at"], brs[i]["n"]])
	return out


# ---------------------------------------------------------------- issue 1077: strain before the split (prototype)
# Off by default (fx.death_story; rendering/effects/death_story="strain"). Every big hull that breaks up (cruiser,
# capital, carrier, barge; every faction but the Chorus, whose rupture has its own story, and never a burnt-out hulk)
# strains along the same break lines its tear and its pieces use: the fracture plan's breaks, which follow the authored
# seams on a new-build hull and the game's own cut plane on an older one. Nothing new is cut or built: the plating in a
# narrow band round each line bulges and ripples (in the power-down material and the tear overlay, the same function),
# hairline cracks light along the lines, and between the chain blasts the hull groans: a spit of sparks, a breath of
# gas and now and then one small plate from a point on a line, with a jolt to the shudder. Then the existing split.
const STRAIN_AMP := 0.010      # of the length: the bulge at full strain (0.0045 did not read in the PC clip at 1236bbc3)
const STRAIN_BAND := 0.05      # of the length: half the width of the buckled band each side of a line
const STRAIN_RIPPLE := 0.06    # of the length: the ripple's wavelength
const STRAIN_JAG := 0.03       # of the length: how far the tear wanders off its straight cut (Ryan on pass 4B)
const STRAIN_PLATE := 0.045    # of the length: the plate size it steps across
const STRAIN_GROANS := {"capital": [0.28, 0.68, 1.02, 1.38, 1.72], "cruiser": [0.30, 0.62, 0.92, 1.20]}
# After the split: the main pieces part by about STORY_TRAVEL of the length and slow (STORY_DAMP a second), the thrown
# fragments slow faster, and the plate cloud is smaller and settles; a warm light sits in each gap for a few seconds so the
# torn decks read. Today's path drifts every piece at a constant speed for good.
const STORY_TRAVEL := 0.22
const STORY_DAMP := 0.5
const STORY_FRAG_DAMP := 0.9
const STORY_DEBRIS_DAMP := 0.8

# One warm light in each break's gap, riding the piece nearest it; the wreck fades it with its fires (update: 0.7 of the
# fire gate) and frees it with the wreck.
static func _gap_lights(fx, s, wreck: Dictionary, plan: Dictionary, xf: Transform3D, only := -1) -> void:
	if fx.quality == "low" or wreck["nodes"].is_empty(): return
	var spots: Array = []
	if not plan.is_empty():
		for bi in (plan["breaks"] as Array).size():
			if only < 0 or bi == only: spots.append(plan["breaks"][bi]["at"])   # issue 1236: only a joint that parted
	elif s.has_meta("death_strain"):
		for line in s.get_meta("death_strain")["lines"]: spots.append(line[0])
	for at in spots.slice(0, 3):
		var best: Node3D = null
		var bd := INF
		for nd in wreck["nodes"]:
			var dd: float = (nd.get_meta("piece_cen", Vector3.ZERO) as Vector3).distance_to(at)
			if dd < bd:
				bd = dd
				best = nd
		if best == null: continue
		var off: Vector3 = (at as Vector3) - (best.get_meta("piece_cen", Vector3.ZERO) as Vector3)
		wreck["lights"].append(fx.light_source(best, off, dcol(s, "rim", FLOOK_W.core(s.faction)), 0.7, 0.35))

static func _strain_begin(fx, s, T: float, tl: DeathTimeline, seeds: PackedVector3Array, lines: Array) -> void:
	var L: float = s.hull.L
	var use: Array = lines.duplicate()
	if use.is_empty():
		for i in maxi(seeds.size() - 1, 0):
			use.append([(seeds[i] + seeds[i + 1]) * 0.5, (seeds[i + 1] - seeds[i]).normalized()])
	if use.is_empty(): use.append([s.hull.core, Vector3.RIGHT])
	var at := PackedVector4Array()
	var nn := PackedVector4Array()
	for i in 3:
		if i < use.size():
			var a: Vector3 = use[i][0]
			var n: Vector3 = (use[i][1] as Vector3).normalized()
			at.append(Vector4(a.x, a.y, a.z, 1.0))
			nn.append(Vector4(n.x, n.y, n.z, L * STRAIN_BAND))
		else:
			at.append(Vector4.ZERO)
			nn.append(Vector4(1.0, 0.0, 0.0, 1.0))
	var full: float = maxf(tl.cut - 0.3, 0.5)
	# The exact-edge tell sits on the saved mesh, so its hull keeps the rigid lean but not the old plane's vertex bulge.
	var amp := 0.0 if s.faction == "sunward" else L * STRAIN_AMP
	var strain := {"at": at, "n": nn, "lines": use.slice(0, 3), "k": Vector3(amp, TAU / maxf(L * STRAIN_RIPPLE, 0.001), 0.0),
		"t": Vector2(0.10, full), "hair": Vector3(maxf(L * 0.005, 0.005), TAU / maxf(L * 0.03, 0.001), 3.0),
		"jag": Vector2(L * STRAIN_JAG, L * STRAIN_PLATE),
		"groans": STRAIN_GROANS.get(s.death_tier, STRAIN_GROANS["cruiser"])}
	s.set_meta("death_strain", strain)
	# the power-down materials built on the kill frame so far; the rest pick it up as they are built (_power_surface)
	for m in s.get_meta("death_power", []):
		_strain_uniforms(m, strain, 0.0)


# The strain's uniforms on one material; `t0` is where its clock starts (0 for death_age, the death's start for scene_t).
static func _strain_uniforms(m: ShaderMaterial, strain: Dictionary, t0: float) -> void:
	m.set_shader_parameter("fx_strain_at", strain["at"])
	m.set_shader_parameter("fx_strain_n", strain["n"])
	m.set_shader_parameter("fx_strain_k", strain["k"])
	var t: Vector2 = strain["t"]
	m.set_shader_parameter("fx_strain_t", Vector2(t0 + t.x, t0 + t.y))


# One groan of the straining hull, at a point on one of its break lines (the plating found from outside, as the chain
# blasts find theirs). Dim on purpose: the chain blasts stay the loud beats.
static func _groan(fx, s, i: int) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var strain: Dictionary = s.get_meta("death_strain", {})
	if strain.is_empty(): return
	var h = s.hull
	var L: float = h.L
	var line: Array = strain["lines"][i % (strain["lines"] as Array).size()]
	var at: Vector3 = line[0]
	var n: Vector3 = line[1]
	var r := _death_rng(s)
	for k in i: r.randf()
	var across := n.cross(Vector3.UP)
	if across.length() < 0.1: across = n.cross(Vector3.FORWARD)
	across = across.normalized()
	var reach: float = absf(across.x) * h.L * 0.5 + absf(across.y) * h.H * 0.5 + absf(across.z) * h.W * 0.5
	var hit := {}
	for attempt in 3:
		var q: Vector3 = at + across * reach * r.randf_range(-0.8, 0.8)
		hit = h.ray(q + Vector3.UP * L, Vector3.DOWN) if attempt < 2 else h.ray(q + across * L, -across)
		if not hit.is_empty() and absf(((hit["p"] as Vector3) - at).dot(n)) <= L * STRAIN_BAND: break
		hit = {}
	if hit.is_empty(): return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var p: Vector3 = pose * (hit["p"] as Vector3)
	var nw: Vector3 = (pose.basis * (hit["n"] as Vector3)).normalized()
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	if fx.quality != "low":
		_burn_split_sparks(fx, 5, 4)  # direction, life, speed
	if i % 2 == 1:
		_spawn_ship_debris(fx, s, p if _pilot_surface_death(s) else p + nw * L * 0.015,
			inherited + nw * L * 0.05, 1, L * 0.008, 0.9, false, pose)
	if s.death_tier == "capital":
		s.set_meta("death_jolt", fx.now)


# Where a point of the tear sits on the plating: on line A (or B for a capital's odd blasts), at s_frac across.
static func _tear_point(s, s_frac: float, line_b: bool) -> Dictionary:
	var gm: Array = s.get_meta("death_grow", [])
	if gm.size() < 4: return {}
	var g: Vector3 = gm[0]
	var half: float = gm[1]
	var at: Vector3 = gm[2]
	var axis: Vector3 = gm[3]
	if line_b and s.has_meta("death_line_b"):
		at = s.get_meta("death_line_b")[0]
		axis = s.get_meta("death_line_b")[1]
	var q: Vector3 = at + g * half * s_frac
	var L: float = s.hull.L
	var hit: Dictionary = s.hull.ray(q + Vector3.UP * L, Vector3.DOWN)
	if hit.is_empty():
		hit = s.hull.ray(q - g * L, g)
	if hit.is_empty(): return {}
	# keep it on the line even where the ray met a tower to one side of it
	if absf(((hit["p"] as Vector3) - at).dot(axis)) > L * 0.08: return {}
	return hit


static func _queue_chain_blasts(fx, s, T: float, tl: DeathTimeline, cause: String) -> void:
	# The successive pane catches are the tell. A generic blast reads as one white crack.
	if s.has_meta("glass_tell_origin"): return
	for i in tl.chain.size():
		fx.later(T + float(tl.chain[i]), _chain_blast.bind(fx, s, i, tl, cause, T))
	# Issue 3139 run 6: enrich Meridian's pre-split tell (+0.5 to +2.0 s) with authored capacitor pops, spark bursts
	# and short seam arcs along the exact cut lines without touching fx.rng.
	if MERIDIAN.active(s) and tl.cut >= 0.7:
		var beats: Array = MERIDIAN.TELL_BEATS_BIG if s.death_big else MERIDIAN.TELL_BEATS_SMALL
		for i in beats.size():
			var at := float(beats[i]) * tl.cut
			if at < tl.cut - 0.06:
				fx.later(T + at, _meridian_tell_beat.bind(fx, s, i, beats.size()))


static func _meridian_tell_beat(fx, s, i: int, total: int) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var line_b: bool = s.has_meta("death_line_b") and i % 2 == 1
	var frac := lerpf(-0.72, 0.72, (float(i) + 0.5) / float(maxi(total, 1)))
	var hit := _tear_point(s, frac, line_b)
	if hit.is_empty(): hit = _tear_point(s, frac * 0.5, line_b)
	if hit.is_empty(): hit = _tear_point(s, 0.0, false)
	if hit.is_empty(): return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var p: Vector3 = pose * (hit["p"] as Vector3)
	var n: Vector3 = (pose.basis * (hit["n"] as Vector3)).normalized()
	var p2 := Vector3.INF
	var span := 0.34 if i % 2 == 0 else -0.34
	var hit2 := _tear_point(s, clampf(frac + span, -0.82, 0.82), line_b)
	if not hit2.is_empty():
		p2 = pose * (hit2["p"] as Vector3)
	MERIDIAN.tell_beat(fx, s, p, n, pose, i, p2)


# Issue 1875: instead of walking the tear, the explosions start at the killing hit and run lengthwise over the
# plating. Pick the surface points after the kill frame, then use the same flash, smoke, light and spark pools.
const COOKOFF_START := 0.28


static func _cookoff_begin(fx, s, T: float, tl: DeathTimeline, cause: String) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var h = s.hull
	var last: Array = s.get_meta("last_hit")
	var lp: Vector3 = last[0]
	var shot: Vector3 = (last[1] as Vector3).normalized()
	var L: float = h.L
	var first: Dictionary = h.ray(lp - shot * L * 0.08, shot)
	if first.is_empty() or (first["p"] as Vector3).distance_to(lp) > L * 0.12:
		_queue_chain_blasts(fx, s, T, tl, cause)
		return
	var hit: Vector3 = first["p"]
	var box: AABB = h.box
	var end_x: float = box.end.x - L * 0.12 if hit.x < box.get_center().x else box.position.x + L * 0.12
	var out := Vector3(0.0, 0.65, signf(hit.z - h.c.z)).normalized()
	var sites: Array[Dictionary] = [first]
	var count := 4 if tl.tier == "capital" else 3
	for i in range(1, count):
		var q := Vector3(lerpf(hit.x, end_x, float(i) / float(count - 1)), h.c.y, h.c.z)
		var site: Dictionary = h.ray(q + out * L, -out)
		if site.is_empty(): site = h.ray(q + Vector3.UP * L, Vector3.DOWN)
		if not site.is_empty(): sites.append(site)
	if sites.size() < 2:
		_queue_chain_blasts(fx, s, T, tl, cause)
		return
	var spacing := (tl.cut - COOKOFF_START - 0.28) / float(maxi(sites.size() - 1, 2))
	for i in sites.size():
		var px := lerpf(94.0, 128.0, float(i) / float(sites.size() - 1))
		fx.later(T + COOKOFF_START + spacing * float(i), _cookoff_blast.bind(fx, s, sites[i], px))


static func _cookoff_blast(fx, s, site: Dictionary, px: float) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var p: Vector3 = pose * (site["p"] as Vector3)
	var n: Vector3 = (pose.basis * (site["n"] as Vector3)).normalized()
	_blast(fx, s, p, n, px, dcol(s, "light", s.fac.damage_glow), pose)
	if s.death_tier == "capital":
		s.set_meta("death_jolt", fx.now)


static func _chain_blast(fx, s, i: int, tl: DeathTimeline, cause: String, T: float) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var n_chain := tl.chain.size()
	var line_b: bool = s.has_meta("death_line_b") and i % 2 == 1
	# Behind the tear's tip (it moves from -1.15 to 1.15 of the half span between tear_open and tear_full); a lance cut
	# is drawn at once, so its blasts simply walk the line.
	var u: float = (float(tl.chain[i]) - tl.tear_open) / maxf(tl.tear_full - tl.tear_open, 0.01)
	var frac: float = clampf(-1.15 + 2.3 * u - 0.2, -0.85, 0.85)
	if cause == "cut" or line_b:
		frac = lerpf(-0.7, 0.7, (float(i) + 0.5) / float(n_chain))
	var hit := _tear_point(s, frac, line_b)
	if hit.is_empty():
		hit = _tear_point(s, frac * 0.5, line_b)
	if hit.is_empty(): return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var p: Vector3 = pose * (hit["p"] as Vector3)
	var n: Vector3 = (pose.basis * (hit["n"] as Vector3)).normalized()
	# Keep the legacy flash target for other factions. The Sunward pilot scales this down at the seam.
	_blast(fx, s, p, n, 100.0 if s.death_tier == "cruiser" else 84.0, boom_col(s, "spark", FLOOK_W.core(s.faction)), pose)
	# The pilot's short soot release grows from the crack. Do not send a detached wisp out ahead of it.
	if fx.quality != "low":
		var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
		if MERIDIAN.active(s):
			MERIDIAN.chain_sparks(fx, s, p, n, inherited)   # issue 3139 r4: no white cotton puff
			fx.rng.randf()   # the puff's draw, so the shared sequence stays as it was
		elif not _sunward_tear(s) and s.faction != "glasswrights":
			# Issue 3887 (RULEBOOK 6.9a): the release is an authored thread spray rooted on the crack, or the Chorus ichor
			# vent (was a pooled glowing puff sprite thrown off the crack)
			if s.faction == "chorus":
				DEATH_VFX.emit_chorus_ichor(fx, s, p, n, fx.now, s.hull.L * 0.08, 0.6, inherited, null, pose)
			else:
				BEATS.piece(fx, s, "chain_release", str(BEATS.THREAD_KIND.get(s.faction, "lw_impact_threads_macro")), p, n,
					fx.now, s.hull.L * 0.12 / BEATS.REACH_SHARE, 0.55, boom_col(s, "spark", FLOOK_W.core(s.faction)), 2.0,
					inherited, 1.0)
			fx.rng.randf()   # the old sprite's seed
	if s.death_tier == "capital":
		s.set_meta("death_jolt", fx.now)


# One staged picture from the route B pictures (the rebake of issue 426), sized in pixels at the battle camera. `frame`
# maps the source ship's own space to the world where the picture is born (a drifting wreck piece), for the stray guard.
# `cooling` (issue 3887, a wreck secondary): 1 at the split, stepping down with BEATS.late; it dims the body's glow and
# its light smoothly (the pale switch alone only drops the counted flash).
static func _blast(fx, src, p: Vector3, n: Vector3, px: float, tint: Color, frame = null, pale := false,
		staged_chain := true, anchor: Node3D = null, seam_index := -1, cooling := 1.0) -> void:
	_boom += 1
	_blast_inner(fx, src, p, n, px, tint, frame, pale, staged_chain, anchor, seam_index, cooling)
	_boom -= 1


static func _blast_inner(fx, src, p: Vector3, n: Vector3, px: float, tint: Color, frame = null, pale := false,
		staged_chain := true, anchor: Node3D = null, seam_index := -1, cooling := 1.0) -> void:
	if not p.is_finite(): return
	var compact := _sunward_tear(src)
	# The tell is a seam flash, not a preview of the reactor blast. Wreck secondaries stay seam-anchored.
	var tell := compact and staged_chain and not pale
	var share := remap(clampf(px, 84.0, 128.0), 84.0, 128.0, 0.22, 0.30) if tell \
		else remap(clampf(px, 76.0, 140.0), 76.0, 140.0, 0.25, 0.42)
	# Issue 3887 (R2): a Sunward wreck secondary keeps the same cooling as every other faction's (pale books no flash, the
	# card's glow and its light dim with the heat), and its drawn card holds the secondary's own size (75 to 100 px)
	var secondary := not tell and not staged_chain
	if compact and (tell or not staged_chain) and load("res://fx/layers/core.gd").sunward_chain_blast(fx, src, p, n, frame,
			src.death_tier, share, tint, tell, anchor, seam_index, pale if secondary else false,
			cooling if secondary else 1.0, maxf(px, SECONDARY_FLOOR_PX) if secondary else 0.0):
		if fx.quality != "low": _burn_split_sparks(fx, 5, 4)
		return
	if tell:
		# Missing atlas: the stock card still stays local and never gets the old hull-wide light.
		px = minf(px * 0.30, src.hull.L * 0.18 / STAGING_UNITS_PER_PIXEL)
	var soft: bool = pale or fx.reduce_flashing or not fx.flash_at(p, fx.now, px * STAGING_UNITS_PER_PIXEL, px, 0.16)
	var core = load("res://fx/layers/core.gd")
	var tier: String = src.death_tier
	core.death_body(fx, src, p, n, fx.now, tier, soft, frame, px / core.death_pixels(tier), 0.27, src.faction, false, anchor,
		cooling, SECONDARY_FLOOR_PX if secondary else 0.0)
	# issue 1077 (prototype): Ryan on pass 4B, "way too much smoke": a strained death's blasts keep one smaller puff
	if not compact:
		# Issue 3139: a Meridian pop is crisp, no gas clump; it still rolls the clump's draws (dry), so the shared and the
		# ship's own random sequences, and every chip and wreck spin rolled from them, stay as they were (r3).
		var dry := MERIDIAN.active(src)
		if fx.death_story: _smoke_clump(fx, src, p, n, px * 0.6, 0.55, frame, 0.06, 1, 1, dry, anchor)
		else: _smoke_clump(fx, src, p, n, px * 0.9, 0.70, frame, 0.06, 2, 3, dry, anchor)
	if tell:
		fx.light(p, fx.now, 0.13, 1.8, tint, 3, CORE_LIGHT_REACH[src.death_tier] * share)
	else:
		fx.light(p + n * 0.6, fx.now, 0.40 if soft else 0.25, 5.0 * cooling, tint, 0)
		if secondary and src.has_meta("death_secondary_lights"):
			(src.get_meta("death_secondary_lights") as Array).append([fx.now, 5.0 * cooling, 5.0])
	if fx.quality != "low":
		_burn_split_sparks(fx, 5, 4)  # life, cone, speed


const CORE_VEIL_DELAY := 0.45


# Issue 3887 (R2): how hot a split vent is when its joint opens `delay` seconds after the core: the one BEATS.late curve,
# rounded to the authored delay (a Glasswright late snap at 0.95 s on a 0.28 s core vents at 0.87, not full heat).
static func split_vent_heat(delay: float) -> float:
	return BEATS.late(snappedf(maxf(delay, 0.0), 0.001))


static func _sunward_tear(s) -> bool:
	return PILOT.death_key(s) == PILOT.SUNWARD and not melting(s)


# Issue 1558 item 2: the unstrained cruiser's gas veil, born after the core's full-heat window.
static func _core_gas_veil(fx, s, node_ref: WeakRef, local: Vector3, vel: Vector3) -> void:
	if dsmoke(s) <= 0.0: return
	# born 0.45 s after the flash: read the piece where it is now (it drifts), and skip the veil if it is already gone
	var node := node_ref.get_ref() as Node3D
	if not is_instance_valid(node) or node.is_queued_for_deletion() or not node.is_inside_tree():
		return
	var p: Vector3 = node.to_global(local)
	var frame: Transform3D = node.global_transform * Transform3D(Basis.IDENTITY, -(node.get_meta("piece_cen", Vector3.ZERO) as Vector3))
	gas_puff(fx, s, p, Vector3.UP, fx.now, s.hull.L * 0.7, 3.0, vel, frame)


# Issues 2375 and 2698: a heavy vent and a smaller wisp come from the two faces of each open joint.
# The same wake pulls both across the gap. Each root and axis stay in its own moving piece's frame.
static func _queue_split_gas(fx, s, nodes: Array, pieces: Array, plan: Dictionary, seeds: PackedVector3Array,
		bu: Dictionary, release_at: Dictionary) -> int:
	var glass_light: bool = s.faction == "glasswrights" and not melting(s)
	if nodes.size() < 2 or (dsmoke(s) <= 0.0 and not glass_light): return 0
	var queued := 0
	var metal_cruiser: bool = s.death_tier == "cruiser"
	var joints: Array = plan.get("breaks", [])
	if plan.is_empty():
		for i in range(1, seeds.size()):
			joints.append({"at": (seeds[i - 1] + seeds[i]) * 0.5, "n": (seeds[i] - seeds[i - 1]).normalized()})
	var by_piece := {}
	for node: Node3D in nodes: by_piece[int(node.get_meta("piece_i"))] = node
	var held := int(s.get_meta("death_glued_break", -1))
	var main := _first_crack(s, plan)
	var wake: Vector3 = s.get_meta("death_grow", [Vector3.FORWARD])[0]
	var r := RandomNumberGenerator.new()
	r.seed = hash([s.get_meta("death_picture_seed", hash(str(s.id))), "split gas"])
	var tl: DeathTimeline = s.get_meta("death_timeline") if s.has_meta("death_timeline") else null
	var core_at: float = fx.now + (tl.core_delay if tl != null else 0.0)
	# The first face that actually vents gets the flash. A staged or glued joint can open out of plan order.
	var flash := [_split_flash_power(s)]
	var core_vent_queued := false
	# Cruiser pairs have a combined reach of at most half a hull length, including the card width.
	# Give the metal cruiser's lead jet more of that budget, and leave the Chorus wisp pair alone.
	# Smaller ships need longer jets in proportion to their hull to read at the battle camera.
	var reach := Vector2(0.38, 0.26)
	if s.death_tier == "cruiser": reach = Vector2(0.31, 0.155) if metal_cruiser else Vector2(0.27, 0.19)
	elif not s.death_big: reach = Vector2(0.56, 0.42)
	var openings: Array = []
	for i in joints.size():
		if i == held and (bu.get("kind") != "late" or not bu.has("child_node")): continue
		var joint: Dictionary = joints[i]
		for pair in joint.get("label_pairs", [Vector2i(int(joint.get("parent", i)), int(joint.get("piece", i + 1)))]):
			openings.append([i, joint, pair])
	for opening in openings:
		var i: int = opening[0]
		var joint: Dictionary = opening[1]
		var pair: Vector2i = opening[2]
		var a := pair.x
		var b := pair.y
		if not by_piece.has(a) or not by_piece.has(b): continue
		# The crack starts opening when either face pulls away. The last staged pair releases together.
		var opens_at := minf(release_at.get(a, INF), release_at.get(b, INF))
		if i != held and opens_at == INF: continue
		var n: Vector3 = joint["n"]
		if n.is_zero_approx(): continue
		var across := (wake - n * wake.dot(n)).normalized()
		if across.is_zero_approx(): across = n.cross(Vector3.UP).normalized()
		if across.is_zero_approx(): across = n.cross(Vector3.RIGHT).normalized()
		var major := r.randi_range(0, 1)
		var can_lead := metal_cruiser and not core_vent_queued and i != held and opens_at <= core_at
		for index in 2:
			var face := (major + index) % 2 if can_lead else index
			var piece := a if face == 0 else b
			var node: Node3D = by_piece[piece]
			var thick := face == major
			var bias := (Vector3.UP + across * (0.65 if thick else -0.30)).normalized()
			var p := _split_gas_lip(pieces[piece], joint, bias, s.hull.L, b if face == 0 else a)
			if not p.is_finite(): continue
			if _pilot_surface_death(s):
				var skin: Dictionary = s.hull.contact_surface(p, bias)
				# A freshly exposed wall may have no intact plating behind it. The indexed rim
				# is already on this piece, so keep it instead of jumping to another panel.
				if not skin.is_empty() and p.distance_to(skin.p) <= s.hull.L * 0.04:
					p = skin.p
			var flow := (n * (0.90 if face == 0 else -0.90) + across * (0.79 if thick else 0.45)
				+ Vector3.UP * (0.53 if thick else 0.68)).normalized()
			var length: float = s.hull.L * (reach.x if thick else reach.y) * (1.0 if i == main else 0.82)
			# The cruiser starts on the core beat, preferably at the stronger face. Stagger the rest.
			var offset := 0.075 if thick else 0.15
			if can_lead and not core_vent_queued:
				offset = 0.0
				core_vent_queued = true
			# Issue 3887 (Ryan's Dec 9 rule 2): a joint that opens late vents cooler, on the one shared curve: BEATS.late of
			# its delay after the core (full heat for the curve's own 0.35 s, so the opening salvo keeps it; R2 dropped a
			# second 0.45 s grace that held a late snap hot to 0.80 s). Read from the authored delay so frame rounding at a
			# different replay clock never changes a plume.
			var at: float = fx.now + BREAKUP_SNAP_S if i == held else maxf(core_at, opens_at) + offset
			var heat := split_vent_heat(at - core_at)
			var vent := _vent_split_face.bind(fx, s, weakref(node), p, flow, length, r.randf(), thick, flash, heat)
			if i == held:
				if not bu.has("snap_gas"): bu["snap_gas"] = []
				bu["snap_gas"].append(vent)
			else:
				fx.later(at, vent)
			queued += 1
	return 0 if glass_light else queued


static func _split_flash_power(s) -> float:
	var cause: String = s.get_meta("death_cause", "")
	if cause not in ["blast", "big", "flay"]: return 0.0
	var kill: Dictionary = s.get_meta("death_kill", {})
	var weapon := str(kill.get("weapon", ""))
	var power := 0.52 if cause == "big" else 0.26
	if weapon != "" and kill.get("weapon") != null:
		var band := WEAPON_WEIGHT.band(WEAPON_WEIGHT.fire(weapon))
		power = lerpf(0.10, 0.60, float(band) / (WEAPON_WEIGHT.BAND_COUNT - 1))
	return power * (0.36 if s.faction == "chorus" else 1.0)


static func _split_gas_lip(pc: Dictionary, joint: Dictionary, bias: Vector3, L: float, peer := -1) -> Vector3:
	var at: Vector3 = joint["at"]
	var n: Vector3 = joint["n"]
	var labelled := joint.has("label_joint")
	# Labelled rims belong to this exact joint and peer, even where the joint kinks. Never borrow a different rim.
	# Legacy cuts fall back to the cap, then the actual edge of a coarse bucket mesh.
	var keys := ["label_lips"] if labelled else ["lip", "cap", "edge"]
	for key in keys:
		if not pc.has(key): continue
		var lip: PackedVector3Array
		if labelled:
			lip = pc[key].get(Vector2i(joint["label_joint"], peer), PackedVector3Array())
		else:
			lip = pc[key][Mesh.ARRAY_VERTEX] if key == "cap" else pc[key]
		var best := Vector3.INF
		var rank := -INF
		var limit := L * (0.12 if key == "edge" and not joint.has("waves") else 0.07)
		for k in range(0, lip.size(), maxi(1, ceili(float(lip.size()) / 128.0))):
			var p := lip[k]
			var gap := 0.0 if labelled else absf(_break_f(joint, p) if joint.has("waves") else (p - at).dot(n))
			if gap > limit: continue
			var score := (p - at).dot(bias) - gap * 2.0
			if score > rank:
				rank = score
				best = p
		if best.is_finite(): return best
	return Vector3.INF


static func _vent_split_face(fx, s, node_ref: WeakRef, p: Vector3, axis: Vector3, length: float, phase: float,
		thick: bool, flash: Array, heat := 1.0) -> void:
	var node := node_ref.get_ref() as Node3D
	if not is_instance_valid(node) or node.is_queued_for_deletion() or not node.is_inside_tree(): return
	var cen: Vector3 = node.get_meta("piece_cen")
	length *= sqrt(heat)
	if s.faction == "glasswrights":
		# The opening leaks stored light from the moving pane, without any gas card. A delayed pane leaks less: its light
		# cools with the wreck, and a cool one never books a bright flash (issue 3887).
		var frame := node.global_transform * Transform3D(Basis.IDENTITY, -cen)
		var site := frame * p
		fx.record_surface_origin(s, "death vent", site, frame)
		var bright: bool = heat >= 0.5 and fx.flash_at(site, fx.now, length * 0.20, 38.0, 0.10)
		var power: float = (2.2 if bright else 0.8) * heat
		fx.light(site, fx.now, 0.10, power, dcol(s, "light", FLOOK_W.core(s.faction)), 0 if bright else 3)
		if s.has_meta("death_vent_heat"): (s.get_meta("death_vent_heat") as Array).append([fx.now, heat, power])
		return
	if s.has_meta("death_vent_heat"): (s.get_meta("death_vent_heat") as Array).append([fx.now, heat, length])
	var ignition: float = 0.0 if fx.reduce_flashing else flash[0] * heat
	flash[0] = 0.0
	if fx.quality == "low": length *= 0.75
	# Keep the cards in the wreck's local frame without mixing them with its hull geometry.
	var mount := node.get_node_or_null(SPLIT_GAS_MOUNT) as Node3D
	if mount == null:
		mount = Node3D.new()
		mount.name = SPLIT_GAS_MOUNT.get_name(0)
		node.add_child(mount)
	var plume: MeshInstance3D = fx.picture("split_gas", DAMAGE_PLUME.material.bind(fx), "SplitGas")
	plume.reparent(mount, false)
	plume.position = p - cen
	plume.extra_cull_margin = length * 2.0
	plume.set_meta("fx_picture_kind", "split_gas")
	var mat := plume.material_override as ShaderMaterial
	var life := SPLIT_GAS_MAX_LIFE if thick else 1.30
	var amount := dsmoke(s) * heat
	DAMAGE_PLUME.set_gas(mat, s.faction, length, 0.33 if thick else 0.29, amount, 0.68 if thick else 0.52)
	mat.set_shader_parameter("split_stream", true)
	mat.set_shader_parameter("sheath_prism", 0.0)
	mat.set_shader_parameter("core_power", 0.0)
	mat.set_shader_parameter("core_clip", DAMAGE_PLUME.CORE_LIFE)
	mat.set_shader_parameter("axis_local", axis)
	mat.set_shader_parameter("phase", phase)
	mat.set_shader_parameter("born", fx.now)
	mat.set_shader_parameter("life_s", life)
	mat.set_shader_parameter("split_fade_start_s", SPLIT_GAS_FADE_S)
	var frame := node.global_transform * Transform3D(Basis.IDENTITY, -cen)
	plume.set_meta("spawn_frame", frame)
	if ignition > 0.0:
		var core = load("res://fx/layers/core.gd")
		var beat := 0.22 * sqrt(ignition)
		var site := plume.global_position
		var span: float = core.death_pixels(s.death_tier) * beat
		if fx.flash_at(site, fx.now, span * STAGING_UNITS_PER_PIXEL, span, DAMAGE_PLUME.CORE_LIFE):
			core.death_body(fx, s, site, node.global_basis * axis, fx.now,
				s.death_tier, false, frame, beat, DAMAGE_PLUME.CORE_LIFE, s.faction, false, node, heat)
	fx.record_spawn(s, plume.global_position, false, frame)
	if _pilot_surface_death(s): fx.record_surface_origin(s, "death vent", plume.global_position, frame)
	fx.later(fx.now + life, _return_split_gas.bind(fx, weakref(plume), int(plume.get_meta("pic_gen"))))


static func _split_gas_cards(node: Node3D) -> Array[Node]:
	var mount := node.get_node_or_null(SPLIT_GAS_MOUNT)
	return mount.get_children() if mount != null else []


static func _return_split_gas(fx, plume_ref: WeakRef, gen: int) -> void:
	var plume := plume_ref.get_ref() as MeshInstance3D
	if not is_instance_valid(plume) or plume.is_queued_for_deletion() or not plume.get_meta("pic_live", false): return
	if int(plume.get_meta("pic_gen")) != gen: return  # a cleared wreck may already have lent this card to another split
	plume.reparent(fx, false)
	plume.extra_cull_margin = 0.0
	fx.free_picture(plume_ref, gen)


static func _death_rng(s) -> RandomNumberGenerator:
	if s == null or not (s is Object) or not s.has_method("set_meta"):
		return RandomNumberGenerator.new()
	if not s.has_meta("death_rng"):
		var r := RandomNumberGenerator.new()
		r.seed = hash(str(s.id)) + 101
		s.set_meta("death_rng", r)
	return s.get_meta("death_rng")


# Issue 484: unequal smoke pictures leave the blast at staggered times. Prefer the asymmetric baked seed and
# stretch the small round ones, so the secondary blasts don't leave a ring of matching puffs.
static func _smoke_clump(fx, src, p: Vector3, n: Vector3, px: float, life: float, frame, delay: float, lo: int, hi: int,
		dry := false, anchor: Node3D = null) -> void:
	if dsmoke(src) <= 0.0: return   # R367: a faction whose death has no smoke (the Glasswrights)
	if not p.is_finite(): return
	var r := _death_rng(src)
	var count := r.randi_range(lo, hi)
	var side := Vector3(r.randf_range(-1.0, 1.0), 0.0, r.randf_range(-1.0, 1.0))
	if side.length() < 0.1: side = Vector3.RIGHT
	side = (side - n * side.dot(n)).normalized()
	var units: float = px * STAGING_UNITS_PER_PIXEL
	var seat := _puff_seat(src, p, frame, anchor)
	for j in count:
		var size: float = px * (r.randf_range(0.85, 1.05) if j == 0 else r.randf_range(0.32, 0.68))
		var dir: Vector3 = (n * r.randf_range(0.3, 1.0) + side * r.randf_range(0.2, 1.1) + fx.rdir() * 0.25).normalized()
		var vel: Vector3 = dir * units * r.randf_range(0.10, 0.45) / maxf(life, 0.3)
		# the round baked seeds (s1, s2) read as a flower of equal puffs: the big picture is always the lopsided s0, and
		# only a small one may use a round seed, stretched
		var seed_i: int = 0 if (j == 0 or r.randf() < 0.75) else r.randi_range(1, 2)
		var look := {"seed": seed_i, "spin": r.randf() * TAU, "tone": r.randf_range(0.5, 1.3),
			"shape": Vector2(r.randf_range(1.2, 1.6), r.randf_range(0.6, 0.85)) if seed_i != 0 else Vector2(r.randf_range(0.85, 1.25), r.randf_range(0.85, 1.25))}
		var t: float = delay + (0.0 if j == 0 else r.randf_range(0.04, 0.32))
		var l: float = life * r.randf_range(0.75, 1.0)
		if not dry: fx.later(fx.now + t, _seated_puff.bind(fx, src, seat, size, l, vel, look))


# Issue 4183: a late puff (0.06 to 0.38 s after its blast) leaves from where the blast is by then, not from where it was.
# The seat keeps the point in ship space with the wreck piece it sits on, or the live hull before the split.
static func _puff_seat(src, p: Vector3, frame, anchor: Node3D) -> Dictionary:
	var seat := {"p": p, "frame": frame}
	if not (frame is Transform3D) or is_zero_approx((frame as Transform3D).basis.determinant()):
		return seat
	seat["local"] = (frame as Transform3D).affine_inverse() * p
	if is_instance_valid(anchor):
		seat["piece"] = weakref(anchor)
	elif src != null and is_instance_valid(src.root) and not src.has_meta("death_hidden"):
		seat["hull"] = true
	return seat


# Where that seat is now: {p, frame}, or {} when its piece has left the field (a puff there would hang in empty space).
static func _puff_site(src, seat: Dictionary) -> Dictionary:
	if seat.has("piece"):
		var piece := (seat["piece"] as WeakRef).get_ref() as Node3D
		if not is_instance_valid(piece) or not piece.is_inside_tree() or piece.is_queued_for_deletion(): return {}
		var cen: Vector3 = piece.get_meta("piece_cen", Vector3.ZERO)
		var at := piece.global_transform * Transform3D(Basis.IDENTITY, -cen)
		return {"p": at * (seat["local"] as Vector3), "frame": at}
	if seat.has("hull") and src != null and is_instance_valid(src.root) and not src.has_meta("death_hidden"):
		var pose := _death_pose(src, src.get_meta("death_motion", Transform3D.IDENTITY))
		return {"p": pose * (seat["local"] as Vector3), "frame": pose}
	return {"p": seat["p"], "frame": seat["frame"]}


static func _seated_puff(fx, src, seat: Dictionary, px: float, life: float, vel: Vector3, look: Dictionary) -> void:
	var site := _puff_site(src, seat)
	if not site.is_empty(): _smoke_one(fx, src, site["p"], px, life, site["frame"], vel, look)


static func _smoke_one(fx, src, p: Vector3, px: float, life: float, frame, vel: Vector3, _look: Dictionary) -> void:
	gas_puff(fx, src, p, (Vector3.UP + vel.normalized()).normalized(), fx.now,
		px * STAGING_UNITS_PER_PIXEL, life, vel, frame)


static func gas_puff(fx, src, p: Vector3, n: Vector3, at: float, length: float, life: float,
		vel := Vector3.ZERO, frame = null, density := 0.85) -> void:
	var faction: String = src.faction if is_instance_valid(src) else FLOOK_W.FALLBACK
	var plume := DAMAGE_PLUME.puff(fx, faction, p, n, at, length, life, dsmoke(src), vel, density)
	if plume == null: return
	if frame is Transform3D: plume.set_meta("spawn_frame", frame)
	if is_instance_valid(src):
		fx.record_spawn(src, p, false, frame)
		if _pilot_surface_death(src) and frame is Transform3D: fx.record_surface_origin(src, "death puff", p, frame)


# Beat 2's flash lands on the lip of the torn face. If it cannot vent, it keeps a small local puff and real debris.
static func _big_core(fx, s, node_ref: WeakRef, local: Vector3, R: float, tint: Color, cause: String, tl: DeathTimeline,
		gas_vents: int, joint: Vector3, seam_index := -1) -> void:
	var node := node_ref.get_ref() as Node3D
	if not is_instance_valid(node) or node.is_queued_for_deletion():
		fx.resolve_death_core(s, false)
		return
	var p: Vector3 = node.to_global(local)
	var piece_cen := Vector3.ZERO
	var pc_v: Variant = node.get_meta("piece_cen", Vector3.ZERO)
	if pc_v is Vector3:
		piece_cen = pc_v
	var frame: Transform3D = node.global_transform * Transform3D(Basis.IDENTITY, -piece_cen)
	if _pilot_surface_death(s): fx.record_surface_origin(s, "death fireball", p, frame)
	if seam_index >= 0:
		s.set_meta("death_active_seam_idx", seam_index)
	var capital := tl.tier == "capital"
	var away_l: Vector3 = (s.get_meta("death_grow", [Vector3.UP])[0] as Vector3)
	var away_w: Vector3 = (s.xf().basis * away_l).normalized() if away_l.length() > 0.01 else Vector3.UP
	# One light spills across both faces from just inside the open joint. The fire still starts on the lip.
	var light_at := p + (frame * joint - p).limit_length(float(s.hull.L) * 0.10) if joint.is_finite() else p
	if joint.is_finite() and MERIDIAN.active(s): light_at = frame * joint   # issue 3139 r3: the bar sits on the joint, not the bite
	_core_flash(fx, p, R, 70.0, tint, null, Vector3.ZERO, s, tl.tier, frame, node, away_w, light_at)
	fx.resolve_death_core(s, true, p, node)
	# Labelled hulls only vent through their open joints. Keep the short body fallback for v1 hulls.
	var needs_body: bool = gas_vents == 0 and not _uses_label_split(s) and not _sunward_tear(s)
	if needs_body:
		_queue_body_puff(fx, s, p, frame, 180.0, node)
	# Strained and capital wrecks do not get the old broad gas veil.
	if needs_body and not capital and not fx.death_story and fx.quality != "low":
		fx.later(fx.now + CORE_VEIL_DELAY, _core_gas_veil.bind(fx, s, node_ref, local,
			s.get_meta("death_velocity", Vector3.ZERO) * 0.5))
	if fx.quality != "low":
		# The split already throws real chips and plates. An unvented core adds only two pieces, not a fan of lines.
		_burn_split_sparks(fx, 22 if capital else 16)
		if gas_vents == 0:
			var L: float = s.hull.L
			var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
			var drift := away_w * L * (0.12 if cause in ["big", "ram"] else 0.06)
			_spawn_ship_debris(fx, s, p, inherited + drift, 2, L * 0.012, STORY_DEBRIS_DAMP, false, frame)
	# The old Glasswright dust used five draws per sprite. Keep downstream timings and scatter seeded.
	var style := boom_style(s)
	if style == "shatter" and fx.quality != "low": _burn_split_sparks(fx, 36)
	if style == "peel": fx.dim_scene(fx.now + 0.20)


static func _queue_body_puff(fx, s, p: Vector3, frame: Transform3D, px: float, node: Node3D = null) -> void:
	if dsmoke(s) <= 0.0: return
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	var seat := _puff_seat(s, p, frame, node)
	fx.later(fx.now + 0.12, _seated_puff.bind(fx, s, seat, px, 1.0, inherited * 0.5, {"seed": 0}))


# Keep the retired streaks' RNG draws so later beats and debris keep their original scatter.
static func _burn_split_sparks(fx, count: int, draws_each := 5) -> void:
	for i in count * draws_each:
		fx.rng.randf()


# R367 (issue 1399, Ryan's look pass): a styled faction's small hull has no smoke body, so its pop needs its own light: a
# short flash in the faction's light colour with a white star. Its intensity
# (2.4) is under fx.FLASH_I, so fx.spr would not book it: it books itself (Artoo on PR 1400), and with reduce flashing or
# a full flash budget it becomes the same soft lift fx.spr gives a refused flash.
# R398: the acid's tell. Only where the acid hit (fx_weapons keeps the last MELT_SPOTS hull hits as "acid_spots"; the
# last hit, then a surface point, when none is recent), a ragged patch of glowing plating spreads until
# the hull parts. One overlay per mesh (the tear is not drawn on a melt death, so the overlay slot is free).
static func _melt_glow(fx, s, T: float, tl: DeathTimeline) -> void:
	var spots: Array = []
	var stored: Array = s.get_meta("acid_spots", [])
	for sp in stored:
		if T - float(sp[1]) <= 6.0: spots.append(sp[0])
	# Neon on PR 1646: an acid burn tick can kill a turn or more after the volley. Its stored hits are still where the
	# acid is, so the last three of them win over a later non-acid hit.
	if spots.is_empty():
		for sp in stored.slice(maxi(stored.size() - 3, 0)): spots.append(sp[0])
	if spots.is_empty():
		var last: Array = s.get_meta("last_hit", [])
		if last.size() >= 1: spots.append(last[0])
	if spots.is_empty():
		var hit := _small_hit(fx, s)
		if not hit.is_empty(): spots.append(hit["p"])
	var rad: float = s.hull.L * (0.10 if s.death_big else 0.24)
	var arr := PackedVector4Array()
	for i in 6:
		var v: Vector3 = spots[spots.size() - 1 - i] if i < spots.size() else Vector3.ZERO
		arr.append(Vector4(v.x, v.y, v.z, rad * (1.0 if i == 0 else 0.8)))
	var m: ShaderMaterial = fx.mat(SH.MELT_GLOW, 1)
	if s.faction == "eclipse":
		var col: Color = s.acid_colour()
		var rgb := Vector3(col.r, col.g, col.b)
		m.set_shader_parameter("hot", rgb * 0.85)
		m.set_shader_parameter("deep", rgb * 0.40)
	m.set_shader_parameter("spots", arr)
	m.set_shader_parameter("n_spots", mini(spots.size(), 6))
	m.set_shader_parameter("rise", Vector2(T - 0.05, T + maxf(tl.cut, 0.3)))
	s.set_meta("death_melt_spots", spots)
	_set_death_overlays(s, m)


static func _fac_pop(fx, s, p: Vector3, L: float, gas_vents: int) -> void:
	_boom += 1
	_fac_pop_inner(fx, s, p, L, gas_vents)
	_boom -= 1


static func _fac_pop_inner(fx, s, p: Vector3, L: float, gas_vents: int) -> void:
	if fx.quality == "low": return
	_burn_split_sparks(fx, 18)
	if gas_vents == 0:
		var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
		_spawn_ship_debris(fx, s, p, inherited, 1, L * 0.015, STORY_DEBRIS_DAMP)


# R367 round 2 (issue 1399): the Sunward Crusade's magazines go off as an even row down the broadside during the tell, a
# drumbeat a quarter second apart (deaths_and_hits.md, "How each faction dies"): each a small ember pop on the plating.
# Small pops (under fx.FLASH_I), so they never spend the flash budget the core flash needs.
static func _drumbeat(fx, s, T: float, tl: DeathTimeline) -> void:
	var n := 7 if s.death_tier == "capital" else (5 if s.death_big else 3)
	var step: float = minf(0.25, maxf(float(tl.cut) * 0.9, 0.3) / float(n))
	# the broadside that faces the camera, so the row reads (Ryan's clip review, round 2)
	var side := 1.0
	if is_instance_valid(fx.camera): side = 1.0 if (s.xf().affine_inverse() * fx.camera.global_position).z >= s.hull.c.z else -1.0
	for b in n:
		fx.later(T + step * float(b), _drum_pop.bind(fx, s, b, n, side))


static func _drum_pop(fx, s, b: int, n: int, side: float) -> void:
	_boom += 1
	_drum_pop_inner(fx, s, b, n, side)
	_boom -= 1


static func _drum_pop_inner(fx, s, b: int, n: int, side: float) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var h = s.hull
	var x: float = h.box.position.x + h.L * (0.08 + 0.84 * (float(b) + 0.5) / float(n))
	var hit: Dictionary = h.ray(Vector3(x, h.c.y, h.c.z + side * h.W * 2.0), Vector3(0.0, 0.0, -side))
	if hit.is_empty(): return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var pw: Vector3 = pose * hit["p"]
	var nw: Vector3 = (pose.basis * (hit.get("n", Vector3(0.0, 0.0, side)) as Vector3)).normalized()
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	# issue 1752: one magazine pulse per accepted pop (a hidden hull or a missed ray above plays nothing)
	var sx = fx.sound() if fx.has_method("sound") else null
	if sx != null:
		sx.play("death_magazine", {"pos": pw, "death": true})
	var origin: Vector3 = pw if _pilot_surface_death(s) else pw + nw * h.L * 0.015
	if _pilot_surface_death(s): fx.record_surface_origin(s, "death flash", origin, pose)
	# Magazine pops stay soft. Stage 2 uses canonical death_sunward_core without legacy heavy_hit overlays.
	if _sunward_tear(s):
		DEATH_VFX.emit_sunward_seam_blast(fx, s, origin, nw, fx.now, s.death_tier, 0.24, true, pose, null,
			"magazine_pop", -1, 0.30)
	else:
		load("res://fx/layers/core.gd").death_body(fx, s, origin, nw, fx.now, s.death_tier, true, pose, 0.12, 0.30)
	fx.rng.randf()   # The old magazine sprite used one seed.
	_burn_split_sparks(fx, 8, 2)  # direction


# R367 round 2: the Hullbreakers' patch plates tear loose during the tell, four to six of them spinning off from scattered
# spots on the hull (a frigate two), each a torn plate from the shared pool with its rim in the faction's colour.
static func _patch_tear(fx, s, T: float, tl: DeathTimeline) -> void:
	var n := 6 if s.death_tier == "capital" else (4 if s.death_big else 2)
	var span: float = maxf(float(tl.cut) * 0.85, 0.3)
	for b in n:
		fx.later(T + span * (float(b) + fx.rng.randf() * 0.6) / float(n), _patch_plate.bind(fx, s))


static func _patch_plate(fx, s) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var h = s.hull
	var x: float = h.box.position.x + h.L * fx.rng.randf_range(0.1, 0.9)
	var z: float = h.c.z + h.W * fx.rng.randf_range(-0.4, 0.4)
	var hit: Dictionary = h.ray(Vector3(x, h.c.y + h.L, z), Vector3.DOWN)
	if hit.is_empty(): return
	var pw: Vector3 = s.to_world(hit["p"])
	var nw: Vector3 = (s.xf().basis * (hit.get("n", Vector3.UP) as Vector3)).normalized()
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	_spawn_ship_debris(fx, s, pw + nw * h.L * 0.01, inherited + (nw + fx.rdir() * 0.4).normalized() * h.L * 0.09, 1, h.L * 0.035, STORY_DEBRIS_DAMP)


# R367 round 2: the Hegemony Navy breaks with no fire in the gap: blue-white arcs jump it for a third of a second as the
# pieces part. Each arc runs from a point on one main piece's torn face to the nearest point on the next piece's torn face
# (their arc_sites, read at the strike, so the arc follows the pieces as they move), an authored arc pinned at both ends
# inside the gap cap (issue 3887, fx_death_beats.gd arc_jump; the Meridian set draws its own split discharge). Called by
# _break_up_inner as the wreck is made, so a late cold cut still gets its arcs.
static func _arcs(fx, s) -> void:
	if fx.ships.get(s.id) != s or fx.quality == "low": return
	var wreck: Dictionary = {}
	for w in fx.dstate.get("wrecks", []):
		if w.get("id", "") == s.id and not w.get("hulk", false): wreck = w
	var nodes: Array = []
	for nd in wreck.get("nodes", []):
		if is_instance_valid(nd) and (nd as Node3D).has_meta("arc_sites"): nodes.append(nd)
	if nodes.size() < 2: return
	if s.has_meta("death_gap"):
		# issue 1236 round 4 (audit): across the crack that opened, not the joint a breakup keeps glued
		var gap: Array = s.get_meta("death_gap")
		var pair: Array = []
		for k in gap:
			for nd in nodes:
				if int(nd.get_meta("piece_i", -1)) == int(k): pair.append(nd)
		if pair.size() == 2: nodes = pair
	var n := 14 if s.death_tier == "capital" else (10 if s.death_big else 4)
	s.set_meta("death_arcs", [])
	for j in n:
		fx.later(fx.now + 0.36 * float(j) / float(n), _arc_strike.bind(fx, s, weakref(nodes[0]), weakref(nodes[1])))
	if MERIDIAN.active(s):
		s.set_meta("death_ticks", [])
		MERIDIAN.late_ticks(fx, s, nodes[0], nodes[1])   # issue 3139: late capacitor ticks in the drifting halves


static func _arc_strike(fx, s, ra: WeakRef, rb: WeakRef) -> void:
	_boom += 1
	_arc_strike_inner(fx, s, ra, rb)
	_boom -= 1


static func _arc_strike_inner(fx, s, ra: WeakRef, rb: WeakRef) -> void:
	var na = ra.get_ref()
	var nb = rb.get_ref()
	if not is_instance_valid(na) or not is_instance_valid(nb): return
	var sa: PackedVector3Array = (na as Node3D).get_meta("arc_sites")
	var sb: PackedVector3Array = (nb as Node3D).get_meta("arc_sites")
	if sa.is_empty() or sb.is_empty(): return
	# from a point on one face to one of the other face's points (not always the nearest), so the bolts cross the gap at
	# angles and read as lightning, not as cracks along the seam (Ryan's clip review, round 2)
	var a: Vector3 = (na as Node3D).to_global(sa[fx.rng.randi() % sa.size()])
	var b: Vector3 = (nb as Node3D).to_global(sb[fx.rng.randi() % sb.size()])
	var d: float = a.distance_to(b)
	if d < 1e-3: return
	if not MERIDIAN.active(s):
		# Issue 3887 (RULEBOOK 6.9a; Ryan's Dec 9 rules): authored arcs pinned on real face sites inside the gap cap, or a
		# same-face tree once the pieces are too far apart (fx_death_beats.gd arc_jump), never a code zig-zag ribbon.
		var used: Array = BEATS.arc_jump(fx, s, na, nb, a, b)
		a = used[0]
		b = used[1]
	# Stage 2 (#3562): on a Meridian hull death_meridian_arc_blast owns the split discharge; no old hairline zig-zags in the
	# initial 0..0.36 s split window (post-split late_ticks still fire on drifting faces). Both paths spend the two draws the
	# old ribbon and contact pop made, so the shared sequence stays as it was.
	fx.rng.randf()
	fx.rng.randf()
	(s.get_meta("death_arcs", []) as Array).append([a, b, na, nb])


# R367 (issue 1399): an Eclipse hull peels during the tell: shade plates lift away band by band, a beat apart, from the
# stern forward (deaths_and_hits.md, "How each faction dies"). Each band throws two torn plates (the shared plate pool, its
# rim in the faction's colour).
static func _peel(fx, s, T: float, tl: DeathTimeline) -> void:
	var bands := 6 if s.death_tier == "capital" else (4 if s.death_big else 2)
	var span: float = maxf(float(tl.cut) * 0.85, 0.3)
	for b in bands:
		fx.later(T + span * float(b) / float(bands), _peel_band.bind(fx, s, b, bands))


static func _peel_band(fx, s, b: int, bands: int) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden") or fx.ships.get(s.id) != s: return
	var h = s.hull
	var x: float = h.box.position.x + h.L * (float(b) + 0.5) / float(bands)
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	for k in 2:
		var z: float = h.c.z + (1.0 if k == 0 else -1.0) * h.W * fx.rng.randf_range(0.1, 0.4)
		var hit: Dictionary = h.ray(Vector3(x, h.c.y + h.L, z), Vector3.DOWN)
		if hit.is_empty(): continue
		var pw: Vector3 = s.to_world(hit["p"])
		var nw: Vector3 = (s.xf().basis * (hit.get("n", Vector3.UP) as Vector3)).normalized()
		_spawn_ship_debris(fx, s, pw + nw * h.L * 0.01, inherited + nw * h.L * 0.06, 1, h.L * 0.03, STORY_DEBRIS_DAMP)


# Beat 3: secondaries on each piece, each lighting its own piece. They go off in groups, one per piece, 0.05 s apart,
# so a group counts as one flash (FLASH_WINDOW) and the budget keeps them bright; any the budget turns down draw soft.
static func _schedule_secondaries(fx, s, wreck: Dictionary, pieces: Array, seeds: PackedVector3Array, T: float, tl: DeathTimeline) -> void:
	var nodes: Array = wreck["nodes"]
	if nodes.is_empty() or tl.secondaries <= 0: return
	var sunward := _sunward_tear(s)
	var limit: int = mini(tl.secondaries, 2) if (sunward and String(fx.quality) == "low") else tl.secondaries
	var per: int = ceili(float(limit) / float(nodes.size()))
	var groups: int = maxi(per, 1)
	var made := 0
	for j in nodes.size():
		var node: Node3D = nodes[j]
		if sunward and node.has_meta("glued"): continue
		var sites: PackedVector3Array = node.get_meta("sec_sites", PackedVector3Array())
		if sites.is_empty(): continue
		var seam_ids: PackedInt32Array = node.get_meta("sec_seam_indices", PackedInt32Array())
		for k in groups:
			if made >= limit: break
			# issue 484: not an even beat; each group lands up to 40 percent of a step early or late (seeded per ship)
			var step_t: float = (tl.sec_to - tl.sec_from) / maxf(groups - 1, 1)
			var jit: float = _death_rng(s).randf_range(-0.4, 0.4) * step_t if k > 0 else _death_rng(s).randf_range(0.0, 0.3) * step_t
			var t := T + tl.sec_from + step_t * k + jit + j * 0.05
			var sidx := k % sites.size()
			var seam_i := int(seam_ids[sidx]) if sidx < seam_ids.size() else -1
			fx.later(t, _secondary_on.bind(fx, s, weakref(node), sites[sidx], seam_i))
			made += 1


# Up to five sites on one piece's own plating, facing up toward the battle camera, spread apart.
static func _piece_sites(h, seeds: PackedVector3Array, cen: Vector3, count: int, plan := {}, index := -1, off_break := 0.0) -> PackedVector3Array:
	return _piece_sites_in(h.sp, h.sn, seeds, cen, count, plan, index, off_break)


# Issue 2966 r9 (Neon look r8: a pure-white orb in the open stern cavity, clipping hard across the fin). Traced on a
# headless replay of the pilot row: the still at split + 2.0 s lands on a post-split secondary (_secondary_on), a staged
# blast card up to 140 px at the battle camera (about 10 game units, two thirds of the Vigil's beam), whose plating site
# was drawn next to the torn stern face after the rebake, so the card sat in the open rooms. Sunward secondaries now
# keep off the breaks (this share of the length), so they go off on whole plating, and their card is capped (below).
const SUNWARD_SITE_OFF_BREAK := 0.10
const SUNWARD_SECONDARY_MAX_PX := 100.0
# The playbook's floor for a wreck secondary's drawn size at the battle camera (issue 484); issue 3887 holds it on the card.
const SECONDARY_FLOOR_PX := 75.0


# The same on plain arrays, so the worker cut can do it ahead of the death (issue 484 profiling: 2.4 ms per big break on
# the death frame in the sandbox).
static func _piece_sites_in(sp: PackedVector3Array, sn: PackedVector3Array, seeds: PackedVector3Array, cen: Vector3, count: int, plan := {}, index := -1, off_break := 0.0) -> PackedVector3Array:
	var own := 0
	var best := INF
	for i in seeds.size():
		var d := cen.distance_to(seeds[i])
		if d < best:
			best = d
			own = i
	if not plan.is_empty() and index >= 0: own = index
	var cand := PackedVector3Array()
	for i in range(0, sp.size(), maxi(1, sp.size() / 400)):
		var q: Vector3 = sp[i]
		if sn[i].y < 0.25: continue
		var mine := 0
		if not plan.is_empty():
			# issue 484: the plan's own pieces; never a site in the bite (that plating is gone)
			if _plan_assign(plan, q) != _plan_main(plan, q): continue
			if off_break > 0.0 and _near_break(plan, q, float(plan["L"]) * off_break): continue
			mine = _plan_main(plan, q)
		else:
			var bd := INF
			for k in seeds.size():
				var d := q.distance_to(seeds[k])
				if d < bd:
					bd = d
					mine = k
		if mine == own or seeds.size() < 2: cand.append(q)
	var out := PackedVector3Array()
	if cand.is_empty(): return out
	if plan.is_empty():
		out.append(cand[cand.size() / 2])
		while out.size() < count and out.size() < cand.size():
			var far := cand[0]
			var fd := -1.0
			for q in cand:
				var nd := INF
				for o in out: nd = minf(nd, q.distance_to(o))
				if nd > fd:
					fd = nd
					far = q
			out.append(far)
		return out
	# issue 484: not spread as far apart as possible (that made an even ring of blasts); random plating, seeded by the
	# piece, so blasts come in clumps and gaps
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector3i((cen * 100.0).round())) + index
	while out.size() < count:
		out.append(cand[r.randi_range(0, cand.size() - 1)])
	return out


static func _near_break(plan: Dictionary, q: Vector3, reach: float) -> bool:
	var breaks: Array = plan["breaks"]
	for b: Dictionary in breaks:
		if absf(_break_f(b, q)) < reach: return true
	return false


static func _seam_piece_pairs(br: Dictionary, bi: int) -> Array[Vector2i]:
	var pairs: Array[Vector2i] = []
	if br.has("label_pairs"):
		var lp: Variant = br.get("label_pairs")
		if lp is Array:
			for item in (lp as Array):
				if item is Vector2i:
					var pv: Vector2i = item
					pairs.append(pv)
		return pairs
	pairs.append(Vector2i(int(br.get("parent", bi)), int(br.get("piece", bi + 1))))
	return pairs


static func _seam_peers_for_piece(br: Dictionary, bi: int, pi: int) -> PackedInt32Array:
	var peers := PackedInt32Array()
	for pair in _seam_piece_pairs(br, bi):
		if pair.x == pi and not peers.has(pair.y):
			peers.append(pair.y)
		elif pair.y == pi and not peers.has(pair.x):
			peers.append(pair.x)
	return peers


static func _assign_sunward_seam_sites(s, wreck: Dictionary, pieces: Array, plan: Dictionary, bu: Dictionary) -> void:
	var breaks: Array = plan.get("breaks", [])
	var held_bi := int(s.get_meta("death_glued_break", -1)) if (not bu.is_empty() and bu.has("child_node")) else -1
	var box: AABB = s.hull.box
	for node: Node3D in wreck["nodes"]:
		if not is_instance_valid(node): continue
		var pi := int(node.get_meta("piece_i", 0))
		var cen := Vector3.ZERO
		var cv: Variant = node.get_meta("piece_cen", Vector3.ZERO)
		if cv is Vector3: cen = cv
		var pc: Dictionary = pieces[pi] if pi >= 0 and pi < pieces.size() else {}
		var sites := PackedVector3Array()
		var seam_ids := PackedInt32Array()
		if not breaks.is_empty():
			var verts: PackedVector3Array = pc.get("lip", pc.get("edge", PackedVector3Array()))
			var seam_tol := maxf(float(s.hull.L) * 0.045, 0.25)
			for bi in breaks.size():
				if bi == held_bi: continue
				var br: Dictionary = breaks[bi]
				var peers := _seam_peers_for_piece(br, bi, pi)
				if peers.is_empty(): continue
				var br_at := Vector3.ZERO
				var at_v: Variant = br.get("at", Vector3.ZERO)
				if at_v is Vector3: br_at = at_v
				var br_n := Vector3.RIGHT
				var n_v: Variant = br.get("n", Vector3.RIGHT)
				if n_v is Vector3 and n_v.length_squared() > 1e-6: br_n = n_v.normalized()
				var matched := PackedVector3Array()
				if br.has("label_joint"):
					var ll: Variant = pc.get("label_lips", {})
					if ll is Dictionary:
						var joint_id := int(br["label_joint"])
						for peer in peers:
							var lip: PackedVector3Array = (ll as Dictionary).get(Vector2i(joint_id, peer), PackedVector3Array())
							var step_l := maxi(1, lip.size() / 96)
							for vi in range(0, lip.size(), step_l):
								var lv: Vector3 = lip[vi]
								if lv.is_finite():
									matched.append(lv)
				else:
					var step_v := maxi(1, verts.size() / 96)
					for vi in range(0, verts.size(), step_v):
						var v: Vector3 = verts[vi]
						var gap := absf(_break_f(br, v) if br.has("waves") else (v - br_at).dot(br_n))
						if v.is_finite() and gap <= seam_tol:
							matched.append(v)
				if not matched.is_empty():
					var p0: Vector3 = matched[matched.size() / 2]
					sites.append(p0)
					seam_ids.append(bi)
					if matched.size() >= 3:
						var far := p0
						var best_d := -1.0
						for mv in matched:
							var dd := mv.distance_squared_to(p0)
							if dd > best_d:
								best_d = dd
								far = mv
						if best_d > 0.01:
							sites.append(far)
							seam_ids.append(bi)
				elif not br.has("label_joint"):
					var tang := br_n.cross(Vector3.UP if absf(br_n.y) < 0.9 else Vector3.BACK).normalized()
					var clamped := Vector3(
						clampf(br_at.x, box.position.x, box.end.x),
						clampf(br_at.y + box.size.y * 0.15, box.position.y, box.end.y),
						clampf(br_at.z, box.position.z, box.end.z))
					sites.append(clamped)
					seam_ids.append(bi)
					var off := clamped + tang * minf(box.size.z * 0.22, float(s.hull.W) * 0.22)
					off = Vector3(
						clampf(off.x, box.position.x, box.end.x),
						clampf(off.y, box.position.y, box.end.y),
						clampf(off.z, box.position.z, box.end.z))
					sites.append(off)
					seam_ids.append(bi)
		else:
			var ts := Vector3.ZERO
			var tv: Variant = node.get_meta("tear_site", Vector3.ZERO)
			if tv is Vector3: ts = tv
			sites.append(cen + ts)
			seam_ids.append(0)
		node.set_meta("sec_sites", sites)
		node.set_meta("sec_seam_indices", seam_ids)


static func _sunward_seam_surface_point(s, pc: Dictionary, br: Dictionary, peer := -1) -> Vector3:
	var br_at := Vector3.ZERO
	var at_v: Variant = br.get("at", Vector3.ZERO)
	if at_v is Vector3: br_at = at_v
	var br_n := Vector3.RIGHT
	var n_v: Variant = br.get("n", Vector3.RIGHT)
	if n_v is Vector3 and n_v.length_squared() > 1e-6: br_n = n_v.normalized()
	var h = s.hull
	var L := maxf(float(h.L), 1.0)
	var up_plane := Vector3.UP - br_n * Vector3.UP.dot(br_n)
	if up_plane.length_squared() < 1e-4:
		up_plane = Vector3.FORWARD - br_n * Vector3.FORWARD.dot(br_n)
	up_plane = up_plane.normalized()
	if br.has("label_joint") and not pc.is_empty():
		var try_peers := PackedInt32Array()
		if peer >= 0:
			try_peers.append(peer)
		else:
			for pair in _seam_piece_pairs(br, 0):
				if not try_peers.has(pair.x): try_peers.append(pair.x)
				if not try_peers.has(pair.y): try_peers.append(pair.y)
		for cand_peer in try_peers:
			var lip_p := _split_gas_lip(pc, br, up_plane, L, cand_peer)
			if lip_p.is_finite():
				if _pilot_surface_death(s):
					var skin: Dictionary = h.contact_surface(lip_p, up_plane)
					if not skin.is_empty():
						var sp_v: Variant = skin.get("p")
						if sp_v is Vector3:
							var sp: Vector3 = sp_v
							if lip_p.distance_to(sp) <= L * 0.04:
								return sp
				return lip_p
	if br.has("waves") and not pc.is_empty():
		var wave_p := _split_gas_lip(pc, br, up_plane, L, peer)
		if wave_p.is_finite():
			return wave_p
	var side_plane := br_n.cross(up_plane)
	if side_plane.length_squared() > 1e-4:
		side_plane = side_plane.normalized()
	else:
		side_plane = Vector3.FORWARD
	var dirs: Array[Vector3] = [up_plane, -up_plane, side_plane, -side_plane]
	for d in dirs:
		var hit: Dictionary = h.ray(br_at + d * L, -d)
		if not hit.is_empty():
			var hp: Variant = hit.get("p")
			if hp is Vector3:
				var hp_v: Vector3 = hp
				if hp_v.is_finite():
					return hp_v
	var verts: PackedVector3Array = pc.get("lip", pc.get("edge", PackedVector3Array()))
	if not verts.is_empty():
		var best_v := Vector3.ZERO
		var best_d := INF
		var step_v := maxi(1, verts.size() / 96)
		for vi in range(0, verts.size(), step_v):
			var v: Vector3 = verts[vi]
			if not v.is_finite(): continue
			var d := absf(_break_f(br, v) if br.has("waves") else (v - br_at).dot(br_n))
			if d < best_d:
				best_d = d
				best_v = v
		if best_d < INF:
			if _pilot_surface_death(s):
				var skin: Dictionary = h.contact_surface(best_v, up_plane, true)
				if not skin.is_empty():
					var sp_v: Variant = skin.get("p")
					if sp_v is Vector3:
						var sp: Vector3 = sp_v
						if best_v.distance_to(sp) <= L * 0.04:
							return sp
			return best_v
	return br_at


static func _sunward_seam_anchor(wreck: Dictionary, plan: Dictionary, bi: int, pieces: Array = []) -> Dictionary:
	var breaks: Array = plan.get("breaks", [])
	if bi < 0 or bi >= breaks.size():
		return {}
	var br: Dictionary = breaks[bi]
	var br_at := Vector3.ZERO
	var at_v: Variant = br.get("at", Vector3.ZERO)
	if at_v is Vector3: br_at = at_v
	var by_piece := {}
	for nd: Node3D in wreck.get("nodes", []):
		if not is_instance_valid(nd) or nd.has_meta("glued"): continue
		var pi := int(nd.get_meta("piece_i", -1))
		if pi >= 0:
			by_piece[pi] = nd
	var labelled := br.has("label_joint")
	var joint_id := int(br.get("label_joint", -1))
	var best_node: Node3D = null
	var best_pi := -1
	var best_peer := -1
	var best_has_lip := false
	var best_d := INF
	for pair in _seam_piece_pairs(br, bi):
		for side in 2:
			var pi := pair.x if side == 0 else pair.y
			var peer := pair.y if side == 0 else pair.x
			if not by_piece.has(pi): continue
			var nd: Node3D = by_piece[pi]
			var has_lip := false
			if labelled and pi < pieces.size():
				var pc: Dictionary = pieces[pi]
				var ll: Variant = pc.get("label_lips", {})
				if ll is Dictionary:
					var lip: PackedVector3Array = (ll as Dictionary).get(Vector2i(joint_id, peer), PackedVector3Array())
					has_lip = not lip.is_empty()
			var cen := Vector3.ZERO
			var cv: Variant = nd.get_meta("piece_cen", Vector3.ZERO)
			if cv is Vector3: cen = cv
			var d := cen.distance_squared_to(br_at)
			if best_node == null or (has_lip and not best_has_lip) or (has_lip == best_has_lip and d < best_d):
				best_d = d
				best_node = nd
				best_pi = pi
				best_peer = peer
				best_has_lip = has_lip
	if best_node != null:
		return {"node": best_node, "piece": best_pi, "peer": best_peer}
	return {}


static func _sunward_seam_node(wreck: Dictionary, plan: Dictionary, bi: int, pieces: Array = []) -> Node3D:
	var anchor := _sunward_seam_anchor(wreck, plan, bi, pieces)
	return anchor.get("node", null) as Node3D


const SUNWARD_SPLIT_LIFE := 0.66
const SEAM_BLAST_LIFE := 0.62
const SNAP_BLAST_LIFE := 0.58
const SEAM_BLAST_BEAT := 0.86
const SNAP_BLAST_BEAT := 0.82


# One follow-on seam blast in the ship's own colours (issue 4135). Always the soft card and never a flash booking: the
# lead core blast is the death's one counted flash, so a hull that opens three seams costs the budget what one did.
static func _seam_card(fx, s, p: Vector3, n: Vector3, tier: String, beat: float, frame: Transform3D, node: Node3D,
		role: String, seam_index: int, life: float) -> MeshInstance3D:
	var profile := BREAKUP.of(s.faction)
	return DEATH_VFX.emit_seam_blast(fx, s, p, n, fx.now, tier, beat, true, frame, node, role, seam_index, life, 0.0, 1.0,
		profile["asset"], profile["mode"], FLOOK_W.core(s.faction))


# Issue 4135 (Ryan's pick 3A): every seam that opened goes off, not only the lead one, for every faction. After the lead
# blast at `lead_at` the rest follow as a quick ripple along the hull; a Glasswright seam goes off as the later of its two
# panes lets go (release_at). The joint a late breakup still holds waits for its snap (_snap). The Chorus never comes here
# (its torn faces rupture, _emit_chorus_death_vfx), nor does an acid kill, which melts apart with no blasts (R398).
static func _ripple_seams(fx, s, wreck: Dictionary, plan: Dictionary, pieces: Array, lead_bi: int, held_bi: int,
		lead_at: float, release_at: Dictionary, tint: Color, tl: DeathTimeline) -> void:
	if plan.is_empty() or melting(s): return
	var breaks: Array = plan["breaks"]
	var panes: bool = BREAKUP.of(s.faction)["stagger"] == "panes"
	var order := 0
	for bi in breaks.size():
		if bi == lead_bi or bi == held_bi: continue
		var anchor := _sunward_seam_anchor(wreck, plan, bi, pieces)
		var node: Node3D = anchor.get("node", null) as Node3D
		if node == null: continue
		order += 1
		var pi := int(anchor["piece"])
		var peer := int(anchor["peer"])
		var at := BREAKUP.ripple_at(lead_at, order)
		if panes:
			at = maxf(float(release_at.get(pi, fx.now)), float(release_at.get(peer, fx.now)))
			if at <= fx.now: at = lead_at + BREAKUP.PANE_S * float(order)   # no pane order on this hull: the same beat
		var pc: Dictionary = pieces[pi] if pi >= 0 and pi < pieces.size() else {}
		var local: Vector3 = _sunward_seam_surface_point(s, pc, breaks[bi], peer) - (node.get_meta("piece_cen", Vector3.ZERO) as Vector3)
		var n: Vector3 = breaks[bi].get("n", Vector3.RIGHT)
		fx.later(at, _extra_seam_blast.bind(fx, s, weakref(node), local, n, tint, tl, bi))


static func _extra_seam_blast(fx, s, node_ref: WeakRef, local: Vector3, seam_n: Vector3, tint: Color,
		tl: DeathTimeline, seam_index: int) -> void:
	var node := node_ref.get_ref() as Node3D
	if not piece_open(fx, node) or not node.is_inside_tree():
		return
	var p: Vector3 = node.to_global(local)
	var piece_cen := Vector3.ZERO
	var pc_v: Variant = node.get_meta("piece_cen", Vector3.ZERO)
	if pc_v is Vector3: piece_cen = pc_v
	var frame: Transform3D = node.global_transform * Transform3D(Basis.IDENTITY, -piece_cen)
	var nw: Vector3 = (frame.basis * seam_n).normalized() if seam_n.length_squared() > 1e-6 else frame.basis.y.normalized()
	_seam_card(fx, s, p, nw, tl.tier, SEAM_BLAST_BEAT, frame, node, "seam_break_blast", seam_index, SEAM_BLAST_LIFE)
	fx.light(p, fx.now, 0.20, 2.2, tint, 3, float(CORE_LIGHT_REACH.get(tl.tier, 35.0)) * 0.85, false)


static func _secondary_on(fx, s, node_ref: WeakRef, ship_p: Vector3, seam_index := -1) -> void:
	var node := node_ref.get_ref() as Node3D
	if not piece_open(fx, node): return
	var sunward := _sunward_tear(s)
	if sunward and node.has_meta("glued"): return
	var piece_cen := Vector3.ZERO
	var pc_v: Variant = node.get_meta("piece_cen", Vector3.ZERO)
	if pc_v is Vector3: piece_cen = pc_v
	var frame: Transform3D = node.global_transform * Transform3D(Basis.IDENTITY, -piece_cen)
	var p: Vector3 = frame * ship_p
	# issue 484: secondaries vary plainly in size (the playbook floor is 75 px)
	var px := _death_rng(s).randf_range(76.0, 140.0)
	if sunward: px = minf(px, SUNWARD_SECONDARY_MAX_PX)
	# Issue 3887 (Ryan's Dec 9 rule 2): the secondaries step down as the wreck cools, monotonically. Their size above the
	# playbook's 75 px floor shrinks with BEATS.late, and no secondary is ever bigger than the one before it (the seeded
	# roll still varies the first ones, and is spent as before, but a later roll can no longer jump back up). Once the
	# wreck is under half heat they go off calm (pale: no counted flash), and the body's glow and light dim smoothly with
	# the same heat (cooling), so a blast 3.5 to 4 s after the split never fires at split brightness.
	var heat := BEATS.late(BEATS.since_split(fx, s))
	px = 76.0 + (px - 76.0) * heat
	px = minf(px, float(s.get_meta("death_secondary_px", INF)))
	s.set_meta("death_secondary_px", px)
	var pale := heat < 0.5
	if not s.has_meta("death_secondaries"): s.set_meta("death_secondaries", [])
	(s.get_meta("death_secondaries") as Array).append([fx.now, px, pale, heat])
	_blast(fx, s, p, frame.basis.y.normalized(), px,
		boom_col(s, "spark", FLOOK_W.core(s.faction)), frame, pale, false,
		node, seam_index, heat)


static func _hide_ship(fx, s) -> void:
	s.stop_dead_drive(fx)
	if s.has_meta("death_tell_mesh"):
		var tell := s.get_meta("death_tell_mesh") as MeshInstance3D
		if is_instance_valid(tell):
			tell.hide()
			tell.queue_free()
		s.remove_meta("death_tell_mesh")
	# Eclipse keeps the tear paint on its hidden original hull until ShipView restores the live paint on a rise.
	# Detach the other tear overlays and all melt overlays before the renderer tears down the hull.
	if s.has_meta("death_melt_spots") or (s.has_meta("death_grow") and s.faction != "eclipse"):
		for mesh in s.meshes:
			if is_instance_valid(mesh):
				(mesh as MeshInstance3D).material_overlay = null
	s.set_meta("death_hidden", true)
	s.remove_meta("death_power")
	if s.has_meta("death_power_cache"): s.remove_meta("death_power_cache")
	if s.has_meta("death_power_seen"): s.remove_meta("death_power_seen")
	s.remove_meta("death_poses")
	s.remove_meta("death_label_frames")
	s.hide_live_hull()


# One independent copy of the damaged hull and a cold vent, no fracture upload, fire or lights.
# G2 may release its live ship root as soon as death()'s returned time expires.
static func _hulk(fx, s) -> void:
	if not is_instance_valid(s.root) or fx.ships.get(s.id) != s or s.has_meta("death_hidden"): return
	_power_down_step(fx, s, -1)   # issue 616: the copy takes the power-down materials, all of them (done long before, as a rule)
	var node := Node3D.new()
	node.name = "fx_hulk_" + s.id
	fx.phys_root.add_child(node)
	node.global_transform = s.xf()
	for source in s.meshes:
		if not is_instance_valid(source): continue   # a ship part freed under a live ship (1204 bot runs)
		var original := source as MeshInstance3D
		if not is_instance_valid(original) or original.mesh == null: continue
		var copy := MeshInstance3D.new()
		copy.set_meta(&"wreck_skin", true)
		copy.mesh = original.mesh
		copy.cast_shadow = original.cast_shadow
		node.add_child(copy)
		copy.global_transform = original.global_transform
		for i in original.mesh.get_surface_count():
			var active := original.get_active_material(i)
			if active == null: continue
			var mat: Material = active.duplicate()
			_wreck_power_off(mat)
			copy.set_surface_override_material(i, mat)
	# Keep the opaque wound backs and rims after the live ship is released.
	# Do not copy pooled lights, sparks or the live ship's other emitters.
	for child in s._dmg_root.get_children():
		if child is MeshInstance3D and child.name in ["fx_damage_inside", "fx_damage_marks"]:
			var copy := MeshInstance3D.new()
			copy.set_meta(&"wreck_skin", true)
			copy.name = child.name
			copy.mesh = child.mesh
			copy.material_override = child.material_override
			copy.cast_shadow = child.cast_shadow
			node.add_child(copy)
			copy.global_transform = child.global_transform
	_hide_ship(fx, s)
	var drift := node.basis.x * 0.45
	drift.y = 0.0
	# issue 1586: a burnout drifts dead with a gentle pitch and roll
	var dead_drift: bool = str(s.get_meta("death_cause", "dark")) == "dark"
	_cache_leash_geometry(node)
	var wreck := {"id": s.id, "t0": fx.now, "nodes": [node], "mats": [], "lights": [], "settled": false,
		"fires": [{"node": node, "vel": drift, "ang": Vector3(0.05, 0.035, 0.04) if dead_drift else Vector3(0.01, 0.035, 0.015)}], "speed": 1.0, "hulk": true}
	_set_fate(fx, s, wreck)
	_mark_last_beat(wreck, node)
	# The vent keeps looping on the shader clock. Its density ticks separately from the wreck's motion (R458).
	var hit: Dictionary = s.hull.contact_surface(s.hull.c, Vector3.UP, true) if _pilot_surface_death(s) else \
		s.hull.ray(s.hull.c + Vector3.UP * maxf(s.hull.L, 1.0), Vector3.DOWN)
	if hit.is_empty() and not _pilot_surface_death(s): hit = {"p": s.hull.core, "n": Vector3.UP}
	if not hit.is_empty() and dsmoke(s) > 0.0:
		var p: Vector3 = hit.p
		var n: Vector3 = hit.n
		var vent := DAMAGE_PLUME.build(fx, node, p, (n + Vector3.UP * 0.3).normalized(), maxf(s.hull.L * 0.20, 0.12),
			DAMAGE_PLUME.Form.HULK, s.fac, 0.12, "fx_hulk_vent", s._plume_glow(), s._plume_profile(), s.faction)
		fx.record_spawn(s, vent.global_position, false, node.global_transform)
		if _pilot_surface_death(s): fx.record_surface_origin(s, "death vent", node.to_global(p), node.global_transform)
		fx.later(fx.now + HULK_VENT_TICK, _thin_hulk_vent.bind(fx, weakref(vent), fx.now))
	fx.dstate["wrecks"].append(wreck)
	_cap_wrecks(fx)
	BEATS.on_hulk(fx, s, node, str(s.get_meta("death_cause", "dark")))


static func _thin_hulk_vent(fx, ref: WeakRef, born: float) -> void:
	var vent := ref.get_ref() as MeshInstance3D
	if not is_instance_valid(vent) or not vent.is_inside_tree() or vent.get_parent().is_queued_for_deletion():
		return
	var end := born + DAMAGE_PLUME.HULK_SETTLE_S
	var age: float = DAMAGE_PLUME.HULK_SETTLE_S if fx.now >= end else fx.now - born
	# Keep only one pending tick. A long frame updates once, and the final tick lands at the exact floor.
	if not DAMAGE_PLUME.thin_hulk(vent.material_override, age):
		fx.later(minf(fx.now + HULK_VENT_TICK, end), _thin_hulk_vent.bind(fx, ref, born))


static func _break_up(fx, s, cause: String, tint: Color, job := {}) -> void:
	var t0 := Time.get_ticks_usec()
	_break_up_inner(fx, s, cause, tint, job)
	fx.pend("break_up", t0)


# Issue 4183: where a hull with no pilot tear gives way, in ship space. The middle of its box is empty on a ring, a wing or a
# twin hull, so the kill beat takes the first seam that opens and then real plating there (RULEBOOK 6.7). Only a hull with
# no triangles keeps its middle.
static func _break_seat(s, plan: Dictionary) -> Vector3:
	var h = s.hull
	var hint: Vector3 = h.c
	var breaks: Array = plan.get("breaks", [])
	if not breaks.is_empty():
		hint = breaks[clampi(_first_crack(s, plan), 0, breaks.size() - 1)].get("at", h.c)
	var out: Vector3 = hint - h.c
	var hit: Dictionary = h.contact_surface(hint, out if out.length() > float(h.L) * 0.02 else Vector3.UP, true)
	return hit["p"] if not hit.is_empty() else h.c


static func _break_up_inner(fx, s, cause: String, tint: Color, job: Dictionary) -> void:
	var T: float = fx.now
	var h = s.hull
	var w: int = s.weight
	var k: float = s.scale_k()
	var wet: Dictionary = s.get_meta("death_rupture", {})
	var organic: bool = s.faction == "chorus" or not wet.is_empty()
	var center: Vector3 = s.to_world(h.c)
	var pieces: Array = job.get("out", []) if job.get("out") != null else []
	var meshes: Array = job.get("meshes", [])
	var seeds: PackedVector3Array = job.get("seeds", PackedVector3Array())
	var plan: Dictionary = job.get("plan", {})
	var n_main: int = int(plan["n_main"]) if not plan.is_empty() else pieces.size()
	n_main = mini(n_main, pieces.size())
	s.set_meta("death_split_route", job.get("split_route", "cut" if not pieces.is_empty() else "none"))
	s.set_meta("death_proxy_surfaces_cut", int(job.get("proxy_surfaces_cut", 0)))
	s.set_meta("death_proxy_cut_used", bool(job.get("proxy_cut_used", false)))
	var xf := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	center = xf * h.c
	var break_origin := center
	if _pilot_surface_death(s):
		var tear: Array = s.get_meta("death_tear", [])
		break_origin = xf * (tear[0] as Vector3) if not tear.is_empty() else Vector3.INF
	else:
		break_origin = xf * _break_seat(s, plan)
	var hide_start := Time.get_ticks_usec()
	_finish_wreck_paint(job)
	_hide_ship(fx, s)
	fx.pend("split:hide_hull", hide_start)
	var R: float = h.L * 0.16
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	if int(s.get_meta("death_arch", -1)) == BEATS.ARCH_TORCH and s.has_meta("death_start"):
		# issue 1586 (Neon on PR 1666): the torch's pieces keep the spiral's forward speed (the push's rate), capped
		var ta: float = maxf(fx.now - float(s.get_meta("death_start")), 0.0)
		var rot_t := Basis.from_euler(Vector3(ta * 0.4, ta * 2.4, ta * 0.3))
		inherited += (s.root.global_basis * (rot_t * Vector3(1, 0, 0) * h.L * 1.8 * ta)).limit_length(h.L * 1.2)
	# issue 1077 (prototype): the strained hull's wreck stays grouped where it broke
	var story: bool = fx.death_story and s.death_big and not organic
	var opening_kick: bool = story and _sunward_tear(s) and not s.has_meta("death_spin") and cause != "tidal"
	# Ryan, Nov 21 2026 (in game): frigates and destroyers still broke apart wildly and their pieces spun off very far.
	# With the strained death on, a small metal hull's pieces part the same calm way as a big one's: slow, damped to rest
	# about a fifth of a length apart, turning mostly about the vertical, no shoving from each other
	var calm: bool = fx.death_story and not organic
	if organic:
		pass
	elif calm:
		_spawn_ship_debris(fx, s, break_origin, inherited, 2 + w * 2, h.L * 0.025, STORY_DEBRIS_DAMP, false, xf)
	else:
		_spawn_ship_debris(fx, s, break_origin, inherited, 4 + w * 3, h.L * 0.025, 0.0, false, xf)
	fx.punch(T, 0.018 if s.death_big else 0.006, center)
	fx.shake(T, 0.45 if s.death_big else 0.18, center)
	# the pieces: real parts of the hull, as rigid bodies that drift and burn
	var wreck = {"id": s.id, "t0": T, "nodes": [], "mats": [], "lights": [], "fires": [], "speed": 1.0, "organic": organic, "heat_births": {}, "heat_life": {}, "cut_events": [], "settled": false}
	_set_fate(fx, s, wreck)
	var main_i = -1
	var main_n = -1
	for i in n_main:
		if int(pieces[i]["n"]) > main_n:
			main_n = int(pieces[i]["n"])
			main_i = i
	var phys = bool(fx.dstate.get("physics_on", false))
	# issue 1236 round 4: how this wreck breaks up (two, three or a late snap) and where each piece comes to rest
	var bu := _breakup_layout(fx, s, plan, pieces, n_main, xf, cause, inherited) if story else {}
	var pane_order: Array[int] = []
	if s.has_meta("glass_tell_origin"):
		for i in n_main:
			if not (pieces[i]["surfs"] as Array).is_empty() and i != int(bu.get("child", -1)): pane_order.append(i)
		var hit: Vector3 = s.get_meta("glass_tell_origin")
		pane_order.sort_custom(func(a: int, b: int) -> bool:
			var da := hit.distance_squared_to(pieces[a].get("cen", h.c))
			var db := hit.distance_squared_to(pieces[b].get("cen", h.c))
			return a < b if is_equal_approx(da, db) else da < db)
	var release_at := {}
	var hulk_rests: Array = []   # [node, planned displacement, planned turn] of an unplanned two-piece hulk
	var rupture_faces: Array = []
	var rupture_finishes := {}
	wreck["frags"] = []
	wreck["scorch_mats"] = []
	if melting(s):
		# R398 (1394 PC run): the main pieces' torn faces and scorched plating were built before the kill in the
		# faction's fire colours and showed orange embers where the acid hit. Use the melt palette when the hull breaks.
		var style := dstyle(s)
		var rim: Color = style.get("rim", MELT_STYLE["rim"])
		for i in n_main:
			var mp: Dictionary = pieces[i]
			if mp.has("cap_mat"): _style_heat(mp["cap_mat"], style, "heat_")
			for jm in mp.get("joint_mats", []): _style_heat(jm, style, "heat_")
			for hm in mp.get("hull_mats", []): (hm as ShaderMaterial).set_shader_parameter("fx_scorch_col", rim)
	var small_open_bay: bool = _small_open_bay(s)
	for i in n_main:
		var pc: Dictionary = pieces[i]
		if (pc["surfs"] as Array).is_empty() or i >= meshes.size():
			continue
		var am: ArrayMesh = meshes[i] as ArrayMesh
		if am == null:
			continue
		var cen: Vector3 = pc["cen"] if pc.has("cen") else Vector3.ZERO
		if not pc.has("cen"):
			for p in (pc["pts"] as PackedVector3Array):
				cen += p
			cen /= maxf((pc["pts"] as PackedVector3Array).size(), 1)
		var node: Node3D
		var is_main = i == main_i
		var node_start := Time.get_ticks_usec()
		if phys:
			fx.wake_physics()
			var rb = RigidBody3D.new()
			rb.gravity_scale = 0.0
			rb.axis_lock_linear_y = true
			# Lock altitude at the chosen piece centre while its uneven shape tumbles.
			rb.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
			rb.mass = maxf(float(pc["n"]) / 400.0, 5.0)
			rb.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
			rb.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
			# no engine damping: under Jolt it did not slow the pieces (PC clip at 1236bbc3: the strained pieces kept their
			# speed and drifted 1.9 L apart), so update() slows a strained piece itself, as it does the kinematic tiers
			rb.linear_damp = 0.0
			rb.angular_damp = 0.0
			rb.freeze = s.death_big and not organic
			rb.collision_layer = DEBRIS_LAYER
			# a strained wreck's slow pieces part along their break lines; touching neighbours shoved them a further 0.13 L apart
			rb.collision_mask = HULL_LAYER if calm else HULL_LAYER | DEBRIS_LAYER
			rb.physics_material_override = fx.dstate["bounce"]
			var pts: PackedVector3Array = pc["hull"] if pc.has("hull") else PackedVector3Array()
			if not pc.has("hull"):
				for p in (pc["pts"] as PackedVector3Array):
					pts.append(p - cen)
			if pts.size() >= 4:
				var cs = CollisionShape3D.new()
				cs.shape = pc["shape"] if pc.has("shape") else safe_convex(pts)
				rb.add_child(cs)
			node = rb
		else:
			node = Node3D.new()
		node.name = "fx_wreck_%s_%d" % [s.id, i]
		fx.phys_root.add_child(node)
		node.global_transform = Transform3D(xf.basis, xf * cen)
		fx.pend("split:body_install" if phys else "split:node_install", node_start)
		node.set_meta("piece_cen", cen)
		node.set_meta("piece_i", i)   # issue 1236 round 4: the plan's piece, whatever pieces were skipped (audit)
		_mark_last_beat(wreck, node)
		if float(pc.get("reach", -1.0)) >= 0.0: node.set_meta("reach_pre", float(pc["reach"]))   # issue 1395, _measure_reach
		if s.death_big and not organic:
			node.set_meta("sec_sites", pc["sec_sites"] if pc.has("sec_sites") else _piece_sites(h, seeds, cen, 5, plan, i,
				SUNWARD_SITE_OFF_BREAK if _sunward_tear(s) else 0.0))
		if s.death_big or is_main or small_open_bay: wreck["scorch_mats"].append_array(pc.get("hull_mats", []))
		if not plan.is_empty() and not (plan["breaks"] as Array).is_empty():
			# issue 484: the seam this piece's torn face belongs to (the bite's break where it has one)
			var brs: Array = plan["breaks"]
			var fc := _first_crack(s, plan)
			var seam_b: int = clampi(fc if i in [fc, fc + 1] else mini(i, brs.size() - 1), 0, brs.size() - 1)
			pc["split_at"] = brs[seam_b]["at"]
			pc["split_axis"] = brs[seam_b]["n"]
			pc["split_width"] = h.L * 0.12
		elif s.death_big and not organic and seeds.size() >= 2:
			var seam := mini(i, seeds.size() - 2)
			pc["split_at"] = (seeds[seam] + seeds[seam + 1]) * 0.5
			pc["split_axis"] = (seeds[seam + 1] - seeds[seam]).normalized()
			pc["split_width"] = h.L * 0.04
		var stamp_start := Time.get_ticks_usec()
		var depth := _rupture_depth_plane(pc, cen, seeds, i, h.c, h.L)
		_restamp_interiors(fx, am, pc, wet, rupture_finishes)
		fx.pend("split:restamp_interiors", stamp_start)
		var mesh_start := Time.get_ticks_usec()
		var mi = MeshInstance3D.new()
		mi.name = &"WreckHull"
		mi.set_meta(&"wreck_skin", true)
		mi.mesh = am
		mi.position = -cen
		node.add_child(mi)
		if not organic or not wet.is_empty():
			mi.set_instance_shader_parameter(&"rupture_depth_plane", depth)
		fx.pend("split:mesh_install", mesh_start)
		_cache_leash_geometry(node)
		var piece_mats: Array = []
		var tear_mats: Array = pc.get("joint_mats", []).duplicate()
		if pc.has("cap_mat"):
			tear_mats.append(pc["cap_mat"])
		for mat: ShaderMaterial in tear_mats:
			mat.set_shader_parameter("heat", 0.0)
			if not wet.is_empty():
				mat.set_shader_parameter("chorus_rupture", true)
				RUPTURE.bind_tissue(mat, wet)
			if fx.quality != "low" and not organic and (s.death_big or is_main or small_open_bay): piece_mats.append(mat)
		wreck["mats"].append_array(piece_mats)
		wreck["nodes"].append(node)
		var face_view := Vector3(0, 1, 1).normalized()
		if is_instance_valid(fx.camera): face_view = node.to_local(fx.camera.global_position).normalized()
		var tear_site := _edge_sites(pc, cen, face_view, 1)[0]   # (the piece centre when no cut edge was kept)
		if _pilot_surface_death(s):
			var skin: Dictionary = h.contact_surface(cen + tear_site, face_view, true)
			if not skin.is_empty(): tear_site = skin.p - cen
		else:
			tear_site += face_view * h.L * 0.02
		node.set_meta("tear_site", tear_site)
		# R367 round 2: a Hegemony break's arcs are pinned to points on each piece's own torn face (Artoo on PR 1418)
		if boom_style(s) == "arc": node.set_meta("arc_sites", _edge_sites(pc, cen, face_view, 8, false))
		# Issue 3887 (Ryan's Dec 9 late-aftermath rule 3): every piece keeps real points on its own torn face, so a late
		# cable, arc or spark burst (fx_death_beats.gd) anchors on bulkhead edge sites, never in the gap between pieces. A
		# piece with no kept cut edge gets none (never its centre), and the beats fall back to its tear_site.
		elif not organic: node.set_meta("face_sites", _edge_sites(pc, cen, face_view, 6, false))
		# Issue 3887 (Neon on PR 3970): a labelled (v2) piece between two open joints has one torn face per joint, and its
		# face_sites above spread over both. The Hullbreaker tether seats on the face toward its partner only: the sites of
		# this piece's lip on each neighbouring piece, keyed by that piece's plan index (fx_death_beats.gd gap_sites).
		if not organic and pc.has("label_lips"):
			var by_peer := {}
			for key: Vector2i in (pc["label_lips"] as Dictionary):
				var lip: PackedVector3Array = by_peer.get(key.y, PackedVector3Array())
				lip.append_array(pc["label_lips"][key])
				by_peer[key.y] = lip
			var to_peer := {}
			for peer: int in by_peer:
				var sites := _edge_sites({"lip": by_peer[peer]}, cen, face_view, 6, false)
				if not sites.is_empty(): to_peer[peer] = sites
			node.set_meta("face_sites_to", to_peer)
		# Separate on the board plane while allowing each piece to tumble freely.
		var out: Vector3 = cen - h.c
		out.y = 0.0
		out = out.normalized() if out.length() > 0.01 else Vector3.RIGHT
		# Issue 3887: the torn face's outward normal on the board plane (piece frame), looking back toward the break. Late
		# sparks and ember sprays are thrown along it; Meridian's face pops (meridian.gd _face_pop) aim along it too, as the
		# issue 3139 fixtures always set it (before 3887 live pieces had none and the pops faced the piece's up axis).
		node.set_meta("tear_n", -out)
		if organic:
			# Alternating lateral jets open the body as well as separating its length.
			out = (out + Vector3(0, 0, 0.9 if i % 2 == 0 else -0.9)).normalized()
		var spd: float = (3.5 if organic else ((1.6 if s.death_tier == "capital" else 2.8) if s.death_big else (0.7 if is_main else 2.1))) * maxf(k, 0.5)
		if calm:
			# each main piece parts by about STORY_TRAVEL of the length in all, most of it in the first two seconds
			spd = h.L * STORY_TRAVEL * STORY_DAMP * (0.8 if is_main else 1.0)
			node.set_meta("story_damp", STORY_DAMP)
		var vel: Vector3 = inherited + xf.basis * (out * spd) + fx.rdir() * (0.3 * k if not calm else h.L * 0.004)
		if (cause == "tidal" or (not wet.is_empty() and s.get_meta("death_cause", "") == "tidal")) and fx.well != Vector3.INF:
			vel += (fx.well - center).normalized() * 3.0 * k
		vel.y = 0.0
		# issue 484: the biggest piece of a big hull turns slowly, so it stays readable as the ship's main wreck
		var ang: Vector3 = fx.rdir() * ((0.14 if is_main else 0.35) if s.death_big or calm else (1.1 if is_main else 1.6))
		if (s.death_big or calm) and not organic:
			# Issue 461 (Board, on 484's cruiser at 6.0 s: "the big bow piece reads dim"): the main pieces tumbled on a
			# random axis and by 6 s showed the key light their dark bellies. They now turn mostly about the vertical, with
			# a slight roll and pitch, so their plated tops stay lit while they drift and turn.
			ang = Vector3(ang.x * 0.25, signf(ang.y + 0.001) * maxf(absf(ang.y), 0.08), ang.z * 0.25)
		if s.has_meta("death_spin"):
			# issue 1586: a ram kill spins its pieces hard and off centre, all the same way
			var sp: float = float(s.get_meta("death_spin"))
			ang += Vector3(0.25 * sp, (0.9 if is_main else 1.4) * sp, 0.15)
		var release_delay := 0.0
		if s.death_big and not organic:
			var timeline: DeathTimeline = s.get_meta("death_timeline")
			release_delay = mini(i, n_main - 2) * timeline.spacing
		if not bu.is_empty():
			# issue 1236 round 4: each piece is sent just hard enough that the brakes stop it on its planned rest spot,
			# turned to its planned angle (some lie diagonal), so the pieces spread across the hex and never run together
			# Fable on 33561155: the dying hull's own drift carries on and dies away with the rest (capped at a tenth of
			# the length, so a ship killed mid-move still settles in its hex)
			var disp_i: Vector3 = bu["disp"][i]   # the drift is in it (_breakup_layout), so the hex bound holds for it too
			vel = disp_i * BREAKUP_K_LIN
			# a pure turn on the board plane: any roll or pitch would lift a glued piece's end off the wreck's altitude
			ang = Vector3(0.0, float(bu["yaw"][i]) * BREAKUP_K_ANG, 0.0)
			release_delay = 0.0
			if i != int(bu["child"]): _set_rest(node, disp_i, float(bu["yaw"][i]))
			if i == int(bu["child"]):
				# glued to its neighbour across the joint that has not broken: it rides on that piece (two) until it
				# snaps (late); nothing is released for it here
				bu["child_node"] = node
				bu["child_mats"] = piece_mats
				continue
		elif opening_kick:
			# Two-piece fallback: keep the distance of the old damped drift, including its anchor brake.
			var anchored: bool = fx.dstate.get("anchors", {}).has(s.id)
			_set_rest(node, vel / (BREAKUP_K_LIN if anchored else STORY_DAMP), ang.y / STORY_DAMP)
		if (story or (organic and s.death_big)) and bu.is_empty() and not s.has_meta("death_spin") and cause != "tidal":
			# where it would stop on its own: a Chorus half drifts until the leash's brake, not the strain story's
			hulk_rests.append([node, vel / (MAIN_BRAKE if organic else BREAKUP_K_LIN), ang.y / (MAIN_BRAKE * 0.5 if organic else BREAKUP_K_ANG)])
		if opening_kick:
			node.set_meta("opening_kick_at", T)
			vel = _steer(node, T)[0]
		if not pane_order.is_empty():
			# Install at the original pose, then let the section nearest the hit move first.
			release_delay = pane_order.find(i) * 0.22
		var release_t := T + release_delay
		release_at[i] = release_t
		if node is RigidBody3D:
			if release_delay <= 0.0:
				_release_section(fx, wreck, node, vel, ang, piece_mats, h.L, s.death_big, i, s)
			else:
				wreck["fires"].append({"node": node, "vel": inherited, "ang": Vector3.ZERO, "until": release_t})
				fx.later(release_t, _release_section.bind(fx, wreck, node, vel, ang, piece_mats, h.L, true, i, s))
		else:
			wreck["fires"].append({"node": node, "vel": inherited, "ang": Vector3.ZERO, "until": release_t})
			fx.later(release_t, _release_section.bind(fx, wreck, node, vel, ang, piece_mats, h.L, s.death_big, i, s))
		if organic:
			if pc.has("cap_mat"):
				(pc["cap_mat"] as ShaderMaterial).set_shader_parameter("heat", 0.0)
			if _has_rupture_face(pc):
				var sites := _edge_sites(pc, cen, face_view, 2)
				var site := sites[0]
				var axis := Vector3.RIGHT
				var ax_v: Variant = pc.get("split_axis", Vector3.RIGHT)
				if ax_v is Vector3 and ax_v.length_squared() > 1e-6:
					axis = ax_v.normalized()
				var split_at := Vector3.ZERO
				if h.c is Vector3:
					split_at = h.c
				var sa_v: Variant = pc.get("split_at", split_at)
				if sa_v is Vector3:
					split_at = sa_v
				var towards: Vector3 = split_at - cen
				if axis.dot(towards) < 0.0:
					axis = -axis
				node.set_meta("rupture_face", [site, axis])
				rupture_faces.append([node, site, axis, vel, sites[1]])

	if wreck["fate"] == "hulk" and hulk_rests.size() == 2:
		_pull_in(fx.dstate.get("anchors", {}).get(s.id, {}), hulk_rests)
	if not organic and s.has_meta("death_timeline"):
		wreck["cool"] = (s.get_meta("death_timeline") as DeathTimeline).cool
	# R546: open faces vent shared smoke only where the faction keeps it.
	# R398 melt stays dry. Chorus passes "rupture" here even when acid caused the kill.
	var gas_vents := 0
	if wet.is_empty() and s.get_meta("death_cause", cause) != "melt" and not melting(s):
		gas_vents = _queue_split_gas(fx, s, wreck["nodes"], pieces, plan, seeds, bu, release_at)
	wreck["gas_vents"] = gas_vents
	if not bu.is_empty() and bu.has("child_node"):
		_glue(fx, s, wreck, bu)
	if not organic and _sunward_tear(s) and s.death_big:
		_assign_sunward_seam_sites(s, wreck, pieces, plan, bu)
	if _glass_shard_death(s) and not wreck["nodes"].is_empty():
		_glass_break_scrap(fx, s, wreck["nodes"], pane_order, inherited)
	if story:
		_gap_lights(fx, s, wreck, plan, xf, -1 if bu.is_empty() or bu["kind"] == "three" else _first_crack(s, plan))
	fx.dstate["wrecks"].append(wreck)
	_cap_wrecks(fx)
	if break_origin.is_finite(): BEATS.on_break(fx, s, wreck, cause, break_origin, xf)
	# R367 (issue 1399): Hegemony lightning jumps the gap the moment the pieces part, however late a cold cut split them
	# (Artoo on 1399: a timer from the nominal cut gave up after a second); a no-pieces pop has no gap and gets none
	if boom_style(s) == "arc" and not organic: _arcs(fx, s)
	if organic:
		_emit_chorus_death_vfx(fx, s, xf, center, inherited, rupture_faces)
		if not wet.is_empty():
			_rupture_break(fx, s, wet, xf, inherited, rupture_faces)
		# Issue 1238: a big Chorus rupture is its kill beat. No fireball: the beat (and the death sound's low end) lands
		# just after the skin bursts.
		if s.death_big and s.has_meta("death_timeline"):
			fx.later(T + (s.get_meta("death_timeline") as DeathTimeline).core_delay, func l_rupture_beat() -> void:
				fx.resolve_death_core(s, fx.ships.get(s.id) == s))
		return
	if s.death_big and s.has_meta("death_timeline") and not wreck["nodes"].is_empty():
		# Beat 2: the core flashes at the lip of the torn face, on release for the Sunward.
		var tl: DeathTimeline = s.get_meta("death_timeline")
		var lip: Node3D = wreck["nodes"][0]
		var local: Vector3 = lip.get_meta("tear_site", Vector3.ZERO)
		if not plan.get("bite", {}).is_empty():
			# issue 484: the core goes off in the bite, on the piece nearest it; the bite's fragments and a cloud of
			# plates fly out from there.
			var bc: Vector3 = plan["bite"]["c"]
			var bd := INF
			for nd in wreck["nodes"]:
				var dd: float = (nd.get_meta("piece_cen", Vector3.ZERO) as Vector3).distance_to(bc)
				if dd < bd:
					bd = dd
					lip = nd
			local = lip.get_meta("tear_site") if _pilot_surface_death(s) else bc - (lip.get_meta("piece_cen", Vector3.ZERO) as Vector3)
			_make_frags(fx, s, wreck, job, pieces, n_main, xf, inherited, T, T + tl.core_delay)
			fx.later(T + tl.core_delay, _throw_frags.bind(fx, s, wreck, plan, weakref(lip), tl))
		var joint := Vector3.INF
		var first_bi := _first_crack(s, plan) if not plan.is_empty() else -1
		if (tl.core_delay == 0.0 or MERIDIAN.active(s)) and not plan.is_empty() and not (plan["breaks"] as Array).is_empty():
			joint = plan["breaks"][first_bi]["at"]
		var held_bi := int(s.get_meta("death_glued_break", -1)) if (not bu.is_empty() and bu.has("child_node")) else -1
		if _sunward_tear(s) and not plan.is_empty() and not (plan["breaks"] as Array).is_empty():
			var brs: Array = plan["breaks"]
			var lead_anchor := _sunward_seam_anchor(wreck, plan, first_bi, pieces)
			var lead_node: Node3D = lead_anchor.get("node", null) as Node3D
			if lead_node != null:
				var lead_cen := Vector3.ZERO
				var lcv: Variant = lead_node.get_meta("piece_cen", Vector3.ZERO)
				if lcv is Vector3: lead_cen = lcv
				var lead_pi := int(lead_anchor.get("piece", int(lead_node.get_meta("piece_i", -1))))
				var lead_peer := int(lead_anchor.get("peer", -1))
				var lead_pc: Dictionary = pieces[lead_pi] if lead_pi >= 0 and lead_pi < pieces.size() else {}
				var lead_at := _sunward_seam_surface_point(s, lead_pc, brs[first_bi], lead_peer)
				lip = lead_node
				local = lead_at - lead_cen
				joint = lead_at
				var jat_v: Variant = brs[first_bi].get("at", lead_at)
				if jat_v is Vector3:
					joint = jat_v
		fx.later(T + tl.core_delay, _big_core.bind(fx, s, weakref(lip), local, R, tint, cause, tl, gas_vents, joint, first_bi))
		_ripple_seams(fx, s, wreck, plan, pieces, first_bi, held_bi, T + tl.core_delay, release_at, tint, tl)
		_schedule_secondaries(fx, s, wreck, pieces, seeds, T, tl)
		return
	var flash_site := break_origin
	var flash_frame := xf
	if not wreck["nodes"].is_empty():
		var lip: Node3D = wreck["nodes"][0]
		if small_open_bay and not plan.get("bite", {}).is_empty() and pieces.size() > n_main and meshes.size() >= pieces.size():
			var bite_lip: Node3D = lip
			var bc_s: Vector3 = plan["bite"]["c"]
			var bd_s := INF
			for nd in wreck["nodes"]:
				var dd_s: float = (nd.get_meta("piece_cen", Vector3.ZERO) as Vector3).distance_to(bc_s)
				if dd_s < bd_s:
					bd_s = dd_s
					bite_lip = nd
			_make_frags(fx, s, wreck, job, pieces, n_main, xf, inherited, T, T)
			var tl_small: DeathTimeline = s.get_meta("death_timeline") as DeathTimeline if s.has_meta("death_timeline") else null
			_throw_frags(fx, s, wreck, plan, weakref(bite_lip), tl_small)
		flash_site = lip.to_global(lip.get_meta("tear_site", Vector3.ZERO))
		flash_frame = lip.global_transform * Transform3D(Basis.IDENTITY, -Vector3(lip.get_meta("piece_cen")))
	if not flash_site.is_finite():
		fx.resolve_death_core(s, false)
		return
	if int(s.get_meta("death_arch", -1)) == BEATS.ARCH_ROLL:
		# issue 1586 (Neon on PR 1666): the roll dies without the big fireball: a small spark burst off the vent, no smoke
		BEATS.roll_end(fx, s, flash_site, inherited)
		fx.resolve_death_core(s, true)
		if pieces.is_empty():
			_spawn_ship_debris(fx, s, break_origin, xf.basis.x * 2.0, 1, maxf(h.L * 0.15, 0.3), 0.0, true, xf)
		return
	# A v1 piece may exist without a usable torn edge. Keep one brief puff in that case, never a ring.
	if gas_vents == 0 and s.death_tier != "capital" and not _uses_label_split(s):
		_queue_body_puff(fx, s, flash_site, flash_frame, 218.0 if s.death_tier == "destroyer" else 180.0,
			wreck["nodes"][0] if not wreck["nodes"].is_empty() else null)
	var flash_start := Time.get_ticks_usec()
	var pilot_blast := _core_flash(fx, flash_site, R, 70.0, tint, null, Vector3.ZERO, s, s.death_tier, flash_frame,
		wreck["nodes"][0] if not wreck["nodes"].is_empty() else null, flash_frame.basis.y.normalized())
	if boom_style(s) == "shatter" and fx.quality != "low": _burn_split_sparks(fx, 36)
	if not dstyle(s).is_empty() and not pilot_blast: _fac_pop(fx, s, flash_site, h.L, gas_vents)
	if s.has_meta("death_timeline"):
		_ripple_seams(fx, s, wreck, plan, pieces, _first_crack(s, plan), -1, T, release_at, tint, s.get_meta("death_timeline"))
	fx.pend("split:pop", flash_start)
	fx.resolve_death_core(s, true, flash_site, wreck["nodes"][0] if not wreck["nodes"].is_empty() else null)
	if pieces.is_empty():
		# Restored by the Board (Muse opus_check_701 condition 1): a hull with no pre-cut pieces at the kill frame (a class
		# without buckets, or a cut job not ready) still throws one pooled physical shard and a visible ember, never light
		# and smoke alone.
		_spawn_ship_debris(fx, s, break_origin, xf.basis.x * 2.0, 1, maxf(h.L * 0.15, 0.3), 0.0, true, xf)
		# Issue 3887 (RULEBOOK 6.9a): the ember is the authored ember spray drifting off the break (was a pooled fleck sprite)
		if s.faction != "glasswrights":
			BEATS.piece(fx, s, "lone_ember", BEATS.EMBER_KIND, break_origin, xf.basis.y.normalized(), T, R * 0.6, 5.0, tint,
				1.2, xf.basis.x * 2.0, 1.0)
			fx.rng.randf()   # the old sprite's seed


static func _glass_break_scrap(fx, s, nodes: Array, pane_order: Array[int], inherited: Vector3) -> void:
	# The first section actually releasing sets the birth and keeps the solid spray ahead of the core flash.
	var lip: Node3D = nodes[0]
	for node: Node3D in nodes:
		if not pane_order.is_empty() and int(node.get_meta("piece_i")) == pane_order[0]:
			lip = node
			break
	var cen: Vector3 = lip.get_meta("piece_cen")
	var hint: Vector3 = cen + lip.get_meta("tear_site")
	var frame := lip.global_transform * Transform3D(Basis.IDENTITY, -cen)
	var hit: Dictionary = s.hull.contact_surface(hint, hint - s.hull.c, true)
	if hit.is_empty(): return
	var p: Vector3 = frame * hit["p"]
	var n: Vector3 = frame.basis * hit["n"]
	if PILOT.glass_scrap(fx, s, frame, p, n, inherited):
		fx.record_surface_origin(s, "death debris", p, frame)
	else:
		_spawn_pilot_fallback(fx, s, p, inherited + n, s.hull.L * 0.03, STORY_DEBRIS_DAMP, frame)


# Issue 484: the bite's fragments and the chips along the break, as real pieces of the hull (capped, glowing faces,
# scorched plating). They ride with the wreck until the core flash, then fly out from the bite, tumbling fast. They
# are kinematic (no physics bodies): the 20-death fleet probe keeps its collider count.
static func _make_frags(fx, s, wreck: Dictionary, job: Dictionary, pieces: Array, n_main: int, xf: Transform3D, inherited: Vector3, T: float, hold_until: float) -> void:
	var meshes: Array = job["meshes"]
	var glass_shards := _glass_shard_death(s)
	for i in range(n_main, pieces.size()):
		var pc: Dictionary = pieces[i]
		if (pc["surfs"] as Array).is_empty(): continue
		var am: ArrayMesh = meshes[i]
		var stamp_start := Time.get_ticks_usec()
		_restamp_interiors(fx, am, pc)   # built ahead: the wreck look starts at the death (PR 1902)
		fx.pend("split:restamp_interiors", stamp_start)
		var cen: Vector3 = pc["cen"] if pc.has("cen") else Vector3.ZERO
		var node_start := Time.get_ticks_usec()
		var node := Node3D.new()
		node.name = "fx_wreck_frag_%s_%d" % [s.id, i]
		fx.phys_root.add_child(node)
		node.global_transform = Transform3D(xf.basis, xf * cen)
		fx.pend("split:node_install", node_start)
		node.set_meta("piece_cen", cen)
		if glass_shards: node.set_meta("glass_shard_slot", i - n_main)
		node.set_meta("chip", i >= n_main + int(job.get("plan", {}).get("bite", {}).get("subs", PackedVector3Array()).size()))
		var chips_d: Dictionary = job.get("plan", {}).get("chips", {})
		if bool(node.get_meta("chip")) and not chips_d.is_empty():
			node.set_meta("chip_break", (i - int(chips_d["first"])) / maxi(int(chips_d["per"]), 1))
		var mesh_start := Time.get_ticks_usec()
		var mi := MeshInstance3D.new()
		mi.mesh = am
		mi.position = -cen
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta(&"wreck_skin", true)
		node.add_child(mi)
		var seeds: PackedVector3Array = job.get("seeds", PackedVector3Array())
		mi.set_instance_shader_parameter(&"rupture_depth_plane", _rupture_depth_plane(pc, cen, seeds, i, s.hull.c, s.hull.L))
		fx.pend("split:mesh_install", mesh_start)
		_cache_leash_geometry(node)
		if pc.has("cap_mat"):
			var cm := pc["cap_mat"] as ShaderMaterial
			cm.set_shader_parameter("heat", 0.0)
			if fx.quality != "low":
				wreck["mats"].append(cm)
			# A broad glass pane catches its light as it lets go. Every other chip leaves the hull at full heat (issue
			# 4135: metal chips used to start a third cooled) and goes dark sooner than the big faces.
			wreck["heat_life"][cm] = BREAKUP.CHIP_TAIL_S
			if glass_shards:
				node.set_meta("glass_cap", cm)
			else:
				wreck["heat_births"][cm] = T
		wreck["scorch_mats"].append_array(pc.get("hull_mats", []))
		wreck["frags"].append(node)
		wreck["fires"].append({"node": node, "vel": inherited, "ang": Vector3.ZERO, "until": hold_until})


static func _release_glass_shard(fx, wreck: Dictionary, ref: WeakRef, vel: Vector3, ang: Vector3) -> void:
	var node := ref.get_ref() as Node3D
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return
	if node.has_meta("glass_cap"): wreck["heat_births"][node.get_meta("glass_cap")] = fx.now
	wreck["fires"].append({"node": node, "vel": vel, "ang": ang, "until": fx.now + 8.0, "frag": true,
		"damp": 0.62, "adamp": 0.48})


static func _hold_chip(fx, wreck: Dictionary, nd: Node3D) -> void:
	var best: Node3D = null
	var bd := INF
	for m in wreck["nodes"]:
		if not is_instance_valid(m): continue
		var dd: float = (m as Node3D).global_position.distance_to(nd.global_position)
		if dd < bd:
			bd = dd
			best = m
	if best == null: return
	for f in wreck["fires"]:
		if f.get("node") == nd: f["until"] = fx.now
	wreck["frags"].erase(nd)
	nd.reparent(best, true)
	nd.set_meta("glued", true)
	if not wreck.has("held_chips"): wreck["held_chips"] = []
	wreck["held_chips"].append(nd)


static func _throw_frags(fx, s, wreck: Dictionary, plan: Dictionary, lip_ref: WeakRef, tl: DeathTimeline) -> void:
	var lip := lip_ref.get_ref() as Node3D
	if not is_instance_valid(lip) or lip.is_queued_for_deletion(): return
	var frame: Transform3D = lip.global_transform * Transform3D(Basis.IDENTITY, -(lip.get_meta("piece_cen", Vector3.ZERO) as Vector3))
	var bite: Dictionary = plan["bite"]
	var bc: Vector3 = bite["c"]
	var out_l: Vector3 = bite["out"]
	var L: float = s.hull.L
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	var held := int(s.get_meta("death_glued_break", -1))
	var glass_shards := _glass_shard_death(s)
	var frags: Array = (wreck["frags"] as Array).duplicate()
	if glass_shards:
		var hit: Vector3 = s.get_meta("glass_tell_origin", bc)
		frags = frags.filter(func(nd): return is_instance_valid(nd) and not nd.is_queued_for_deletion())
		frags.sort_custom(func(a: Node3D, b: Node3D) -> bool:
			return hit.distance_squared_to(a.get_meta("piece_cen")) < hit.distance_squared_to(b.get_meta("piece_cen")))
	for nd in frags:
		if not is_instance_valid(nd): continue
		if held >= 0 and int(nd.get_meta("chip_break", -1)) == held:
			# issue 1236 round 4 (audit): a chip on the joint that held stays in its notch, riding on the nearest main piece
			_hold_chip(fx, wreck, nd)
			continue
		if glass_shards:
			var slot := int(nd.get_meta("glass_shard_slot"))
			var fan := lerpf(-1.25, 1.25, float(slot) / float(bite["subs"].size() - 1))
			# The cut seeds are ordered along local X. The fan keeps that order on either hit side.
			var dir := (frame.basis * (out_l * 0.65 + Vector3.RIGHT * fan)).normalized()
			dir.y *= 0.24
			var ease := 0.55 if fx.reduce_motion else 1.0
			var speed := L * (0.21 + absf(fan) * 0.04) * ease
			var at: float = fx.now + frags.find(nd) * 0.14
			for fire in wreck["fires"]:
				if fire["node"] == nd: fire["until"] = at
			fx.later(at, _release_glass_shard.bind(fx, wreck, weakref(nd), inherited + dir * speed,
				Vector3(0.16, fan * 0.38, -0.12) * ease))
			continue
		var cen: Vector3 = nd.get_meta("piece_cen", Vector3.ZERO)
		var chip: bool = nd.get_meta("chip", false)
		var d: Vector3 = (cen - bc).normalized() * 0.6 + out_l * (0.5 if chip else 1.0)
		d += Vector3(fx.rng.randf_range(-0.3, 0.3), 0.0, fx.rng.randf_range(-0.3, 0.3))
		var dw: Vector3 = (frame.basis * d).normalized()
		dw.y *= 0.25
		if fx.death_story:
			# issue 1077 (prototype): thrown slower and slowed, so they settle round the break (about a fifth of the
			# length out at most) instead of crossing hexes
			var vs: Vector3 = inherited + dw.normalized() * L * fx.rng.randf_range(0.10, 0.20) * (0.7 if chip else 1.0)
			wreck["fires"].append({"node": nd, "vel": vs, "ang": fx.rdir() * fx.rng.randf_range(1.0, 2.4), "until": fx.now + 8.0, "frag": true,
				"damp": STORY_FRAG_DAMP, "adamp": 0.35})
			continue
		var v: Vector3 = inherited + dw.normalized() * L * fx.rng.randf_range(0.16, 0.34) * (0.7 if chip else 1.0)
		# they fly for 8 s (a few hull lengths, well spread), then rest, so a long battle does not move them forever
		wreck["fires"].append({"node": nd, "vel": v, "ang": fx.rdir() * fx.rng.randf_range(1.2, 3.0), "until": fx.now + 8.0, "frag": true})
	# a cloud of torn plates of several sizes, spreading and thinning between the pieces; born just outside the bite, so
	# the plates (physics bodies) never start inside a wreck piece's collider and kick it into a spin
	var p: Vector3 = lip.to_global(lip.get_meta("tear_site")) if _pilot_surface_death(s) else frame * (bc + out_l * float(bite["ry"]) * 1.2)
	var big := tl != null and tl.tier == "capital"
	DEBRIS.death_cloud(fx, load("res://fx/fx_death.gd"), s, p, frame.basis * out_l, inherited, big, frame)


static func _has_rupture_face(piece: Dictionary) -> bool:
	for key in ["lip", "edge"]:
		if not piece.get(key, PackedVector3Array()).is_empty():
			return true
	return piece.has("cap") and not piece["cap"][Mesh.ARRAY_VERTEX].is_empty()


# Issue 3562 Stage 2: canonical Chorus vacuum flash-freeze death VFX (death_chorus_rupture hull rupture +
# twin-vent death_chorus_ichor frozen bile spray), preserving true baked olive carapace + yellow-green bile palette.
# Issue 4135 (Ryan's picks 3A and 4A): every torn face opens wet, each with its own tissue rupture and its own ichor vent,
# where only the first face ruptured before and two vents was the most. One wet tearing, not a chain of blasts: the faces
# open a few hundredths of a second apart and the later ruptures are smaller. Low quality keeps one rupture and one vent.
static func _emit_chorus_death_vfx(fx, s, xf: Transform3D, center: Vector3, inherited: Vector3, faces: Array) -> void:
	var L: float = float(s.hull.L)
	var low: bool = String(fx.quality) == "low"
	var rupture_p := center
	var rupture_n := xf.basis.y.normalized()
	var rupture_anchor: Node3D = null
	var rupture_q := Vector3.INF
	var rupture_anchor_b: Node3D = null
	if faces.size() >= 2:
		var a_node: Node3D = faces[0][0]
		var b_node: Node3D = faces[1][0]
		var pa := a_node.to_global(faces[0][1])
		var pb := b_node.to_global(faces[1][1])
		# Issue 3887: the rupture is seated on face A's real socket (was the empty mid-gap point); the fallback vents below
		# alternate between the two torn faces.
		rupture_p = pa
		rupture_q = pb
		rupture_n = (pb - pa).normalized() if pa.distance_squared_to(pb) > 0.0001 else a_node.global_basis.x.normalized()
		rupture_anchor = a_node
		rupture_anchor_b = b_node
	elif faces.size() == 1:
		var a_node: Node3D = faces[0][0]
		rupture_p = a_node.to_global(faces[0][1])
		var f_axis := Vector3.RIGHT
		var fa_v: Variant = faces[0][2]
		if fa_v is Vector3: f_axis = fa_v
		rupture_n = (a_node.global_basis * f_axis).normalized()
		rupture_anchor = a_node
	var rupture_span := maxf(L * (0.48 if s.death_big else 0.40), 2.4)
	DEATH_VFX.emit_chorus_rupture(fx, s, rupture_p, rupture_n, fx.now, rupture_span, 0.90,
		inherited * 0.35 if rupture_anchor == null else Vector3.ZERO, rupture_anchor, xf)
	for i in range(1, 1 if low else faces.size()):
		var face: Array = faces[i]
		var face_node: Node3D = face[0]
		DEATH_VFX.emit_chorus_rupture(fx, s, face_node.to_global(face[1]),
			(face_node.global_basis * (face[2] as Vector3)).normalized(), fx.now + 0.04 * float(i), rupture_span * 0.74, 0.90,
			Vector3.ZERO, face_node, xf)

	# Pressurized frozen bile spray, one vent per torn face and never fewer than two (one on low quality).
	var vent_cap := 1 if low else maxi(faces.size(), 2)
	var emitted_vents := 0
	for i in mini(faces.size(), vent_cap):
		var face: Array = faces[i]
		var node: Node3D = face[0]
		var p := node.to_global(face[1])
		var q := node.to_global(face[4])
		var f_dir := Vector3.RIGHT
		var fd_v: Variant = face[2]
		if fd_v is Vector3: f_dir = fd_v
		var n := (node.global_basis * f_dir).normalized()
		var tangent := (p - q).slide(n).normalized()
		if tangent.is_zero_approx():
			tangent = node.global_basis.z.slide(n).normalized()
		var aim := (n + tangent * (0.62 if i == 0 else -0.52) + Vector3.UP * (0.32 if i == 0 else 0.48)).normalized()
		var vent_root := p   # issue 3887: on the torn face's own socket, no drift into the gap
		DEATH_VFX.emit_chorus_ichor(fx, s, vent_root, aim, fx.now + 0.04 * float(i),
			maxf(L * (0.34 if i == 0 else 0.28), 1.8), 0.84 if i == 0 else 0.74, Vector3.ZERO, node, xf, i)
		emitted_vents += 1
	if emitted_vents < vent_cap:
		var side := xf.basis.z.normalized()
		if side.length_squared() < 1e-6:
			side = Vector3.BACK
		for vi in range(emitted_vents, vent_cap):
			var sgn := 1.0 if vi == 0 else -1.0
			var aim := (side * sgn * 0.85 + xf.basis.y.normalized() * 0.42).normalized()
			var on_b := vi % 2 == 1 and rupture_q.is_finite() and is_instance_valid(rupture_anchor_b)
			DEATH_VFX.emit_chorus_ichor(fx, s, rupture_q if on_b else rupture_p, aim, fx.now + 0.04 * float(vi),
				maxf(L * 0.30, 1.6), 0.80, inherited * 0.35 if rupture_anchor == null else Vector3.ZERO,
				rupture_anchor_b if on_b else rupture_anchor, xf, vi)


static func _rupture_break(fx, s, wet: Dictionary, xf: Transform3D, inherited: Vector3, faces: Array) -> void:
	var core = LAYERS.mod("core")
	var debris = LAYERS.mod("debris")
	var scorch = LAYERS.mod("scorch")
	var L: float = s.hull.L
	var paint: Dictionary = _debris_spec(s).get("surface_finish", {})
	for i in faces.size():
		var face: Array = faces[i]
		var node: Node3D = face[0]
		var p := node.to_global(face[1])
		var q := node.to_global(face[4])
		var f_dir := Vector3.RIGHT
		var fd_v: Variant = face[2]
		if fd_v is Vector3: f_dir = fd_v
		var n := (node.global_basis * f_dir).normalized()
		var tangent := (p - q).slide(n).normalized()
		if tangent.is_zero_approx():
			tangent = node.global_basis.z.slide(n).normalized()
		var aim := (n + tangent * 0.78 + Vector3.UP * (0.36 if i == 0 else 0.68)).normalized()
		var root := p + aim * L * 0.012
		if scorch != null:
			scorch.rupture_lip(fx, wet, p.lerp(q, 0.28), n, tangent, L * 0.26, fx.now, node)
		if debris != null:
			var rib := (q - p).slide(n).normalized()
			if not rib.is_zero_approx():
				debris.organic_strut(fx, wet, p.lerp(q, 0.30) + n * L * 0.016, rib,
					minf(L * 0.14, p.distance_to(q) * 0.52), node)
			debris.organic_death_throw(fx, wet, paint, root, n, aim, L * (0.05 if i < 2 else 0.038), L * 0.32, face[3],
				i == 0 or (i == 1 and fx.quality != "low"))
	if faces.size() >= 2:
		if core != null:
			var a: Node3D = faces[0][0]
			var b: Node3D = faces[1][0]
			var p := a.to_global(faces[0][1])
			var q := b.to_global(faces[1][1])
			var axis := (q - p).normalized() if p.distance_squared_to(q) > 0.0001 else a.global_basis.x.normalized()
			core.rupture_tear(fx, wet, p, axis, L * 0.32, fx.now, a, faces[0][1], b, faces[1][1])   # issue 3887: face A
		return
	if not faces.is_empty():
		var a: Node3D = faces[0][0]
		if core != null:
			core.rupture_tear(fx, wet, a.to_global(faces[0][1]), a.global_basis * faces[0][2], L * 0.20, fx.now)
		return
	var anchor: Dictionary = s.get_meta("death_rupture_anchor", {})
	if anchor.is_empty():
		return
	var p := xf * (anchor["p"] as Vector3)
	var n := (xf.basis * (anchor["n"] as Vector3)).normalized()
	if core != null:
		core.rupture_tear(fx, wet, p, n, L * 0.20, fx.now)
	if debris != null:
		debris.organic_death_throw(fx, wet, paint, p, n, n, L * 0.032, L * 0.26, inherited, true)


# Issue 461: how far a death's core flash lights the hulls round it (world units; hexes are 17.3 across).
const CORE_LIGHT_REACH := {"small": 26.0, "destroyer": 30.0, "cruiser": 35.0, "capital": 52.0}


# Issue 2908 run 6: the glowing scrap must read through the flame: larger motes (about 2 to 3 px at camera 170)
# and brighter than the orange tongues behind them.
# Run 7 (Neon on 47609af1): the second burst still barely read at +0.3 s. It is now two sprays, one each way across
# the tear, each larger and brighter than run 6's single one, so there are about twice the motes through the hold.
const SPLIT_SPARK_PX := 0.55
const SPLIT_SPARK_PX_SECOND := 0.62
const SPLIT_SPARK_POWER := 2.6
const SPLIT_SPARK_POWER_SECOND := 3.4
const SPLIT_SPARK_SIDE := 0.55  # how far each second spray leans across the tear


static func _split_sparks(fx, src, p: Vector3, dir: Vector3, frame, width: float, life: float, pixels: float,
		soft: bool, velocity: Vector3, extra := false, power := SPLIT_SPARK_POWER) -> void:
	var sparks := PILOT.draw(fx, PILOT.HIT, "sparks", p, dir, fx.now, width, life, power, pixels, soft, src, null,
		velocity, frame, true, true)
	if sparks == null: return
	sparks.set_meta("split_extra", extra)
	var mat := sparks.material_override as ShaderMaterial
	mat.set_shader_parameter("metal_mote_tint", dcol(src, "spark", FLOOK_W.core(src.faction)))
	# Sort the glowing scrap over the flame and soot so it stays visible through them.
	mat.render_priority = 2


static func _core_flash(fx, p: Vector3, R: float, px: float, tint: Color, node: Node3D = null, local_p := Vector3.ZERO,
		src = null, band_override := "", frame = null, wreck: Node3D = null, away := Vector3.UP, light_at := Vector3.INF) -> bool:
	_boom += 1
	var authored := _core_flash_inner(fx, p, R, px, tint, node, local_p, src, band_override, frame, wreck, away, light_at)
	_boom -= 1
	return authored


static func _core_flash_inner(fx, p: Vector3, R: float, px: float, tint: Color, node: Node3D = null, local_p := Vector3.ZERO,
		src = null, band_override := "", frame = null, wreck: Node3D = null, away := Vector3.UP, light_at := Vector3.INF) -> bool:
	if is_instance_valid(node): p = node.to_global(local_p)
	if not p.is_finite() or R <= 0.0: return false
	if _pilot_surface_death(src) and frame is Transform3D: fx.record_surface_origin(src, "death flash", p, frame)
	# Main core flashes use the approved row. Issue 462: a cruiser or capital death uses its class's row
	# (band_override), whatever its drawn length.
	var staged: bool = px >= 70.0 and (src == null or not src.squadron)
	var band: String = atlas_band(R / 0.16) if src == null else (src.hull.fx_band() if src.squadron else src.death_tier)
	if band_override != "": band = band_override
	var hero: bool = staged and (band == "capital" or (src != null and src.flagship))
	var shrink := staged and band == "capital"
	var scale := REACTOR_FLASH_SCALE if shrink else 1.0
	# Pixel targets, normal/soft life, then normal/soft size calibration including the battle look's bloom.
	var row: Array = {"small": [CORE_FLASH_PX["small"], 0.18, 0.55, 2.45, 0.884], "destroyer": [CORE_FLASH_PX["destroyer"], 0.19, 0.575, 2.31, 0.9175], "cruiser": [CORE_FLASH_PX["cruiser"], 0.16, 0.20, 1.97, 1.50], "capital": [CORE_FLASH_PX["capital"], 0.22, 0.65, 1.37, 0.96]}[band]
	if staged: px = float(row[0]) * scale
	var bright_divisor := float(row[3])
	var read_px := float(CORE_READ_PX[band])
	var sunward_staged: bool = staged and _sunward_tear(src)
	var meridian_staged: bool = not sunward_staged and staged and MERIDIAN.active(src)
	if meridian_staged:
		# Issue 3562 Stage 2: single canonical RTX 5080 death_meridian_arc_blast flipbook + cold split lights.
		# MERIDIAN.split owns the single flash-budget booking from its actual rendered card footprint and lifetime.
		var soft: bool = bool(fx.reduce_flashing) or String(fx.quality) == "low"
		var blast_shadow: bool = staged and not soft and band in ["cruiser", "capital"]
		var booked := MERIDIAN.split(fx, src, p, away, soft, frame, CORE_LIGHT_REACH[band], light_at, blast_shadow, wreck)
		if src != null:
			src.set_meta("ls_core_refused", not booked)
		return false
	var impact := Vector3.ZERO
	var growth := 1.0
	var allowed: bool
	if sunward_staged:
		var core = load("res://fx/layers/core.gd")
		impact = core.sunward_scale(band, src.flagship, 1.0)
		growth = core.sunward_split_growth(band)
		var sun_fp: Vector3 = DEATH_VFX.sunward_seam_footprint(src, band, 1.0, String(fx.quality) == "low")
		allowed = fx.flash_at_capped(p, fx.now, sun_fp.x, sun_fp.y, sun_fp.z, SUNWARD_SPLIT_LIFE, false, hero or src.death_big)
	else:
		var core = load("res://fx/layers/core.gd")
		var span: float = core.death_pixels(band) if staged else px
		var book_life: float = core.DEATH_LIFE if staged else float(row[1])
		var beat_val: float = 1.0 if staged else px / float(core.death_pixels(band))
		var hull_cap: float = float(src.hull.L) * float(core.DEATH_BODY_MAX_L) * clampf(beat_val, 0.0, 1.0) \
			if (src != null and src.hull != null) else 0.0
		var book_world: float = minf(span * STAGING_UNITS_PER_PIXEL, hull_cap) if hull_cap > 0.0 else span * STAGING_UNITS_PER_PIXEL
		allowed = fx.flash_ok(fx.now, p, book_world, span, book_life, hero, hull_cap)
	if src != null:
		src.set_meta("ls_core_refused", not allowed)
	if not sunward_staged:
		# Issue 3562 Stage 2: single canonical RTX 5080 death core flipbook per faction (Corsair, Eclipse, Glasswright, fallback).
		# Zero legacy lw_flash_glasswright_death / lw_core_glasswright_death / Bezier core_eclipse duplicate overlays.
		var core = load("res://fx/layers/core.gd")
		var soft: bool = fx.reduce_flashing or not allowed
		core.death_body(fx, src, p, away, fx.now, band, soft, frame, 1.0 if staged else px / core.death_pixels(band),
			core.DEATH_LIFE, FLOOK_W.FALLBACK, false, wreck)
		var fallback := FLOOK_W.core(src.faction if src != null else FLOOK_W.FALLBACK)
		var blast_shadow: bool = staged and not soft and band in ["cruiser", "capital"]
		fx.light(p, fx.now, 0.20, 2.0 if soft else 5.4, dcol(src, "light", fallback), 3 if soft else 0,
			CORE_LIGHT_REACH[band], not soft, blast_shadow)
		return false
	if staged:
		# Issue 3562 Stage 2: single canonical RTX 5080 death_sunward_core flipbook anchored to the active break seam.
		var soft: bool = fx.reduce_flashing or not allowed
		var life: float = float(row[2] if soft else row[1])
		var seam_idx := int(src.get_meta("death_active_seam_idx", 0)) if src != null else 0
		DEATH_VFX.emit_sunward_seam_blast(fx, src, p, away, fx.now, band, 1.0, soft, frame, wreck,
			"seam_break_blast", seam_idx, SUNWARD_SPLIT_LIFE)
		var fire_px := impact.x * PILOT.IMPACT_FIRE_SHARE
		if fx.quality != "low":
			var L: float = src.hull.L
			_split_sparks(fx, src, p, away, frame, L * 0.38 * growth, 0.34, fire_px * SPLIT_SPARK_PX * growth, soft, away * L * 0.14)
			var side := away.cross(Vector3.UP if absf(away.y) < 0.9 else Vector3.RIGHT).normalized()
			var wref = weakref(wreck) if is_instance_valid(wreck) else null
			var inv: Transform3D = wreck.global_transform.affine_inverse() if wref != null else Transform3D.IDENTITY
			var p_loc := inv * p
			var frame_loc = (inv * frame) if frame is Transform3D else frame
			var spray_loc: Array[Vector3] = []
			for lean_sign in [1.0, -1.0]:
				spray_loc.append(inv.basis * (away + side * SPLIT_SPARK_SIDE * lean_sign).normalized())
			fx.later(fx.now + PILOT.SPLIT_SPARK_SECOND, func l_split_scrap() -> void:
				var at := p
				var at_frame = frame
				var g := Transform3D.IDENTITY
				var live := false
				if wref != null:
					var w: Node3D = wref.get_ref()
					if is_instance_valid(w):
						g = w.global_transform
						live = true
						at = g * p_loc
						at_frame = (g * frame_loc) if frame_loc is Transform3D else frame
				for i in spray_loc.size():
					var dir: Vector3 = (g.basis * spray_loc[i]).normalized() if live \
						else (away + side * SPLIT_SPARK_SIDE * (1.0 if i == 0 else -1.0)).normalized()
					_split_sparks(fx, src, at, dir, at_frame, L * 0.44 * growth, 0.36,
						fire_px * SPLIT_SPARK_PX_SECOND * growth, soft, dir * L * 0.11, true, SPLIT_SPARK_POWER_SECOND))
		var light_col := dcol(src, "light", FLOOK_W.core(src.faction))
		var light_p := light_at if light_at.is_finite() else p
		var light_life := minf(life, 0.22)
		if soft:
			fx.light(light_p, fx.now, light_life, 2.0, light_col, 3, CORE_LIGHT_REACH[band])
		else:
			fx.light(light_p, fx.now, light_life, 5.4 if shrink else 9.0, light_col, 0, CORE_LIGHT_REACH[band], true,
				band in ["cruiser", "capital"])
		if growth > 1.0:
			fx.light(light_p, fx.now + 0.12, PILOT.SPLIT_FIRE_HOLD - 0.12, 1.6, light_col, 3, CORE_LIGHT_REACH[band])
		return true
	return false


# A released section has its own cooling clock. Neighbouring sections remain
# attached until their cut beat. The last cut releases the final pair together.
# ---------------------------------------------------------------- issue 1236 round 4: breakups (Ryan, Nov 23)
# "have the hulks break up a bit more into 3 pieces and spread them across the hex a bit, so some go more horizontal and
# diagonal to use the hex space more"; "it shouldn't always be the same 'scene' or event. we want variety". A strained big
# hull cut on two joints (fracture_plan) breaks one of three ways, picked from the ship, the cause and where it was hit, so
# a replay breaks the same way:
#   two:   one crack; the piece across the other joint stays glued on, a clean break in two
#   three: both joints part at the death
#   late:  one crack at the death, then the glued pair snaps BREAKUP_SNAP_S later with sparks at the joint
#   cookoff: a hit-rooted run of blasts before the normal split, without a glued joint
# Each released piece is sent so that the brakes (story damping plus MAIN_BRAKE) stop it on a planned rest spot: the end
# pieces out along the hull's line and to one side, the middle one sideways, each turned to its own angle, so the wreck
# fills the hex instead of sitting in one line, and the gaps open before the turns can swing a corner into a neighbour.
const BREAKUP_MIN_PART := 0.6   # the least share of its parting a planned piece keeps in a tight hex
const BREAKUP_HEX_REACH := 1.75  # rest radii: the farthest a planned piece's middle rests from its anchored hex
const HULK_OVERHANG := 0.15      # issue 4135: share of the hex radius a permanent wreck's pieces may spill over it
const HEX_REST_SHARE := 0.8      # the rest radius as a share of the hex's (battle.gd WRECK_LEASH_K)
const SYNTH_YAW := 12.0         # degrees: how far an added breakup joint is turned off square
const BREAKUP_MIN := 0.15       # of the length: the smallest piece a breakup may leave (0.2 left most real hulls in two)
const BREAKUP_SNAP_S := 0.95    # seconds after the split: a late snap
const BREAKUP_K_LIN := STORY_DAMP + MAIN_BRAKE          # per second, how fast a planned piece's drift dies away
const BREAKUP_K_ANG := (STORY_DAMP + MAIN_BRAKE) * 0.5  # ... and its turn
const BREAKUP_WEIGHTS := {"cruiser": [0.35, 0.30, 0.35], "capital": [0.20, 0.40, 0.40]}   # two, three, late
const COOKOFF_CHANCE := 0.25


static func _pick_breakup(fx, s, cause: String, job: Dictionary) -> String:
	var plan: Dictionary = job.get("plan", {})
	if not (fx.death_story and s.death_big and s.faction != "chorus"): return ""
	var has_layout := int(plan.get("n_main", 0)) == 3 and bool(plan.get("breakup", false))
	# Artoo on PR 1737: the cut is made ahead (on load, then at most every CUT_REFRESH seconds as the hull takes damage),
	# so its bite follows an earlier hit. When the killing hit is nearer the other cut joint, that joint cracks first
	# (death_crack) and the bite's joint is the one that holds; no death-frame cut is ever added for it. The Board on
	# e26dab6c: forcing three there would have made three the most common breakup in a real fight.
	var last = s.get_meta("last_hit", [])
	if has_layout and last is Array and last.size() >= 1 and last[0] is Vector3:
		var brs: Array = plan["breaks"]
		var nb := 0
		for bi in brs.size():
			if _joint_gap(brs[bi], last[0]) < _joint_gap(brs[nb], last[0]): nb = bi
		if nb != int(plan["bite_break"]): s.set_meta("death_crack", nb)
	var can_cookoff: bool = s.faction != "glasswrights" and cause in ["blast", "big"] and last is Array and last.size() >= 3 \
		and last[0] is Vector3 and last[0].is_finite() and last[1] is Vector3 and last[1].is_finite() \
		and not last[1].is_zero_approx() and fx.now - float(last[2]) < 2.0
	# breakup_check and the look bench only. A forced cook-off still needs a metal hull and a recent blast hit.
	if s.has_meta("breakup_force"):
		var forced := str(s.get_meta("breakup_force"))
		if (can_cookoff if forced == "cookoff" else has_layout): return forced
	if not has_layout and not can_cookoff: return ""
	# a ram's spin and the dead star's pull part all three at once (Fable on 33561155: the layout bails for both, so a
	# rolled two would strain one joint and part at both); a lance recut and a burnt-out hulk never get here
	if cause == "ram" or cause == "tidal": return "three"
	var kind := _pick_breakup_for(str(s.id), str(s.death_tier), last, cause, can_cookoff)
	if not has_layout: return kind if kind == "cookoff" else ""
	# Fable on 33561155: when the crack moved off the bite, the bite (its core flash, thrown fragments and plates) is on
	# the joint that holds, so that joint must give way too: a moved crack breaks late or in three, never in two
	if kind == "two" and s.has_meta("death_crack"): kind = "late"
	return kind


# The joint that cracks first: the bite's, or the joint nearest a killing hit that came after the cut (death_crack).
static func _first_crack(s, plan: Dictionary) -> int:
	if plan.is_empty(): return 0
	var c := int(s.get_meta("death_crack", -1))
	if c >= 0 and c < (plan["breaks"] as Array).size() and int(plan.get("n_main", 0)) == 3: return c
	return int(plan["bite_break"])


# the seeded pick itself: the ship, the cause and where it was last hit (a quarter-unit grid), so a replay matches
static func _pick_breakup_for(id: String, tier: String, last, cause: String, can_cookoff := false) -> String:
	var r := RandomNumberGenerator.new()
	var hx := 0
	if last is Array and last.size() >= 1 and last[0] is Vector3:
		hx = int(round((last[0] as Vector3).x * 4.0)) * 131 + int(round((last[0] as Vector3).z * 4.0))
	r.seed = hash(id + "|" + cause + "|" + str(hx))
	var w: Array = BREAKUP_WEIGHTS["capital" if tier == "capital" else "cruiser"]
	var u := r.randf()
	# Use the same picker without changing the earlier rolls of hulls that keep their ordinary breakup.
	if can_cookoff and r.randf() < COOKOFF_CHANCE: return "cookoff"
	return "two" if u < float(w[0]) else ("three" if u < float(w[0]) + float(w[1]) else "late")


# The rest spots, as displacements on the board plane from where each piece broke, and the turn about the vertical each
# piece makes on the way. disp and yaw are per main piece (x order); child is the piece glued across the unbroken joint.
static func _breakup_layout(fx, s, plan: Dictionary, pieces: Array, n_main: int, xf: Transform3D, cause := "blast", inherited := Vector3.ZERO) -> Dictionary:
	if n_main != 3 or plan.is_empty() or not bool(plan.get("breakup", false)): return {}
	# a ram's hard spin and the dead star's pull keep their own motion (audit: the plan overwrote them); three pieces part
	if s.has_meta("death_spin") or cause == "tidal": return {}
	var kind := str(s.get_meta("death_breakup", ""))
	# a late lance recut breaks on the cut it already had (cut_prev), which may hold three pieces: they part at once
	if kind == "" or kind == "cookoff": kind = "three"
	var L: float = s.hull.L
	var ax: Vector3 = xf.basis.x
	ax.y = 0.0
	ax = ax.normalized() if ax.length() > 0.01 else Vector3.RIGHT
	var lat := Vector3.UP.cross(ax).normalized()
	var r := RandomNumberGenerator.new()
	r.seed = hash(str(s.id) + "|layout|" + kind)
	var side := 1.0 if r.randf() < 0.5 else -1.0
	var d_ax := L * r.randf_range(0.09, 0.13)
	var d_lat := L * r.randf_range(0.07, 0.11)
	var disp: Array = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	var yaw: Array = [0.0, 0.0, 0.0]
	var p := _first_crack(s, plan)                # the first crack: between pieces p and p + 1
	var lone := 0 if p == 0 else 2                # the piece the first crack frees
	var pair: Array = [1, 2] if p == 0 else [0, 1]
	var sizes: Array = plan["sizes"]
	var parent: int = pair[0] if float(sizes[pair[0]]) >= float(sizes[pair[1]]) else pair[1]
	var child: int = pair[1] if parent == pair[0] else pair[0]
	var out_lone := -ax if lone == 0 else ax
	if kind == "three":
		disp[0] = -ax * d_ax * 1.2 + lat * d_lat * side
		disp[2] = ax * d_ax * 1.2 + lat * d_lat * side * 0.6
		disp[1] = -lat * d_lat * 1.3 * side
		yaw[0] = r.randf_range(0.25, 0.45) * side
		yaw[1] = -r.randf_range(0.45, 0.70) * side
		yaw[2] = r.randf_range(0.20, 0.40) * -side
		child = -1
	else:
		# the lone piece goes out along the line and to one side; the glued pair backs off the other way and turns less
		disp[lone] = out_lone * d_ax * 1.3 + lat * d_lat * side
		yaw[lone] = r.randf_range(0.35, 0.60) * side
		disp[parent] = -out_lone * d_ax * 0.5 - lat * d_lat * 0.5 * side
		yaw[parent] = -r.randf_range(0.15, 0.30) * side
	var glued_b := 1 - p   # the joint that holds (two) or holds a beat (late)
	s.set_meta("death_gap", [p, p + 1])   # the pieces either side of the first crack (the Navy arcs jump that gap)
	if kind != "three": s.set_meta("death_glued_break", glued_b)
	var out := {"kind": kind, "disp": disp, "yaw": yaw, "child": child, "parent": parent, "lone": lone, "side": side,
		"glued_at": plan["breaks"][glued_b]["at"],
		"snap_disp": Vector3.ZERO,
		"snap_yaw": r.randf_range(0.30, 0.55) * -side, "d_ax": d_ax}
	if kind == "late" and child >= 0:
		# the snapped piece leaves the pair away from its parent, along the line
		var away := ax if child > parent else -ax
		out["snap_disp"] = away * d_ax * 1.1 + lat * d_lat * 0.7 * -side
	# Fable on 33561155: the dying hull's own drift carries on and dies away with the rest (capped at a twentieth of the
	# length, so a ship killed mid-move still settles in its hex). It is the same for every piece, so it never parts them.
	var drift: Vector3 = inherited / BREAKUP_K_LIN
	drift.y = 0.0
	drift = drift.limit_length(L * 0.05)
	# a long hull's end pieces already start far out of an anchored hex: their parting is shortened so no piece's middle
	# rests more than BREAKUP_HEX_REACH rest radii from the hex (wreck_hex_check, a dreadnought in a real battle)
	var an = (fx.dstate.get("anchors", {}) as Dictionary).get(s.id)
	if an != null:
		# Issue 4135: each piece's own size counts too, so a wreck that stays for the battle spills at most HULK_OVERHANG over
		# its hex. The parting still never drops under BREAKUP_MIN_PART: the gap between pieces wins over the overhang.
		var reaches: Array = []
		for i in n_main: reaches.append(_rest_reach(an, float(pieces[i].get("reach", 0.0))))
		var reach: float = reaches.min()
		var c0: Vector3 = an["c"]
		var bases: Array = []
		for i in n_main: bases.append(xf * _piece_cen(pieces[i]) - c0 + drift)
		# one shrink for every piece, turns included: shortening one piece's parting while it still turns in full swung
		# it into its neighbour (breakup_check, tight hex)
		var k := 1.0
		for i in n_main:
			if i != child: k = minf(k, _within_k(bases[i], disp[i], reaches[i]))
		if k < 1.0:
			for i in n_main:
				disp[i] = (disp[i] as Vector3) * k
				yaw[i] = float(yaw[i]) * k
		# Artoo on db791b40: where even the least parting leaves a middle out of reach (a piece starting near the edge,
		# the drift, or a late snap), the whole wreck's rest spots move in together, which keeps every gap between pieces.
		# Artoo on 951623ce: the move is found from the smallest circle round the rest spots, so it always fits when the
		# spots can fit at all: the least share of the way to that circle's centre on the hex; a wreck too long to fit
		# at all ends centred on its hex, as far out at each end.
		var spots: Array = []
		for i in n_main:
			var at: Vector3 = bases[i]
			if i == child:
				# it rides its parent, turning with it, then (late) snaps on from there
				var off: Vector3 = (bases[i] as Vector3) - (bases[parent] as Vector3)
				at = (bases[parent] as Vector3) + (disp[parent] as Vector3) + Basis(Vector3.UP, float(yaw[parent])) * off
				if kind == "late": at += out["snap_disp"]
			else: at += disp[i]
			spots.append(Vector2(at.x, at.z))
		var fit: Vector2 = _hex_fit(spots, reach)
		var shift := Vector3(fit.x, 0.0, fit.y)
		if shift != Vector3.ZERO: out["hex_shift"] = shift
		drift += shift
	for i in n_main: disp[i] = (disp[i] as Vector3) + drift
	return out


# How far from its hex's centre a main piece's middle may rest: far enough in that the piece, `half` from middle to tip,
# crosses the hex by at most HULK_OVERHANG, and never past the old BREAKUP_HEX_REACH limit.
static func _rest_reach(an: Dictionary, half: float) -> float:
	var r := float(an["r"])
	return clampf(r / HEX_REST_SHARE * (1.0 + HULK_OVERHANG) - half, 0.0, r * BREAKUP_HEX_REACH)


# Issue 4135: a two-piece hulk has no planned layout (_breakup_layout plans three), so its halves would stop wherever
# they ran to. When that is too far over the hex, both rest spots come in together by the same rules; a pair that
# already fits is left alone.
static func _pull_in(an: Dictionary, rests: Array) -> void:
	if an.is_empty(): return
	var c0: Vector3 = an["c"]
	var k := 1.0
	var reach := INF
	var fits := true
	for row: Array in rests:
		var base: Vector3 = leash_centre(row[0]) - c0
		var lim := _rest_reach(an, leash_half(row[0]))
		reach = minf(reach, lim)
		k = minf(k, _within_k(base, row[1], lim))
		if Vector2(base.x + row[1].x, base.z + row[1].z).length() > lim: fits = false
	if fits: return
	var spots: Array = []
	for row: Array in rests:
		var at: Vector3 = leash_centre(row[0]) - c0 + (row[1] as Vector3) * k
		spots.append(Vector2(at.x, at.z))
	var shift := _hex_fit(spots, reach)
	for row: Array in rests:
		_set_rest(row[0], (row[1] as Vector3) * k + Vector3(shift.x, 0.0, shift.y), float(row[2]) * k)


static func _piece_cen(pc: Dictionary) -> Vector3:
	if pc.has("cen"): return pc["cen"]
	var c := Vector3.ZERO
	var pts: PackedVector3Array = pc.get("pts", PackedVector3Array())
	for p in pts: c += p
	return c / maxf(pts.size(), 1)


# the share of the displacement d from base (BREAKUP_MIN_PART at least, so the pieces still clear each other) that keeps base + d within reach on the board plane
# the one move on the board plane that brings every spot within reach of the hex centre (the origin): none when they
# already are, else the least share of the way to the centre of the smallest circle round them; centred when they cannot fit
static func _hex_fit(spots: Array, reach: float) -> Vector2:
	if _farthest(spots, Vector2.ZERO) <= reach: return Vector2.ZERO
	var circ: Vector3 = _enclosing_circle(spots)   # x, y: the centre; z: the radius
	var to := -Vector2(circ.x, circ.y)
	if circ.z > reach: return to
	var lo := 0.0
	var t := 1.0
	for it in 24:
		var m := (lo + t) * 0.5
		if _farthest(spots, to * m) <= reach: t = m
		else: lo = m
	return to * t


# the farthest of the spots, each moved by d, from the hex centre (the origin)
static func _farthest(spots: Array, d: Vector2) -> float:
	var f := 0.0
	for p in spots: f = maxf(f, ((p as Vector2) + d).length())
	return f


# the smallest circle round two or three spots, as Vector3(centre x, centre y, radius)
static func _enclosing_circle(spots: Array) -> Vector3:
	var best := Vector3(0.0, 0.0, INF)
	for a in spots.size():
		for b in range(a + 1, spots.size()):
			var c: Vector2 = ((spots[a] as Vector2) + (spots[b] as Vector2)) * 0.5
			var r: float = ((spots[a] as Vector2) - c).length()
			if r < best.z and _farthest(spots, -c) <= r + 0.0001: best = Vector3(c.x, c.y, r)
	if spots.size() == 3:
		var A: Vector2 = spots[0]
		var B: Vector2 = spots[1]
		var C: Vector2 = spots[2]
		var dd := 2.0 * (A.x * (B.y - C.y) + B.x * (C.y - A.y) + C.x * (A.y - B.y))
		if absf(dd) > 0.000001:
			var ux := (A.length_squared() * (B.y - C.y) + B.length_squared() * (C.y - A.y) + C.length_squared() * (A.y - B.y)) / dd
			var uy := (A.length_squared() * (C.x - B.x) + B.length_squared() * (A.x - C.x) + C.length_squared() * (B.x - A.x)) / dd
			var r := (A - Vector2(ux, uy)).length()
			if r < best.z: best = Vector3(ux, uy, r)
	if best.z == INF and not spots.is_empty(): best = Vector3((spots[0] as Vector2).x, (spots[0] as Vector2).y, 0.0)
	return best


static func _within_k(base: Vector3, d: Vector3, reach: float) -> float:
	var b2 := Vector2(base.x, base.z)
	var d2 := Vector2(d.x, d.z)
	if (b2 + d2).length() <= reach: return 1.0
	var lo := BREAKUP_MIN_PART
	var hi := 1.0
	if (b2 + d2 * lo).length() > reach: return lo
	for k in 12:
		var m := (lo + hi) * 0.5
		if (b2 + d2 * m).length() <= reach: lo = m
		else: hi = m
	return lo


# A planned piece's rest spot (board plane) and heading. _leash steers it there every frame: it moves at BREAKUP_K_LIN
# times what it has still to go and turns at BREAKUP_K_ANG times what it has still to turn, the same ease-out a drifting
# piece with drag has, but it ends on its spot whatever the slow motion, the physics step or the quality tier.
static func _set_rest(node: Node3D, disp: Vector3, yaw: float) -> void:
	var at: Vector3 = node.global_position + disp
	node.set_meta("rest_at", Vector2(at.x, at.z))
	node.set_meta("rest_yaw", heading(node) + yaw)


static func heading(node: Node3D) -> float:
	var x := node.global_basis.x
	return atan2(-x.z, x.x)


# The piece across the joint that did not break rides on its neighbour: a child of that piece's node, still frozen, so it
# moves and turns with it. A late breakup lets it go BREAKUP_SNAP_S later.
static func _glue(fx, s, wreck: Dictionary, bu: Dictionary) -> void:
	var child: Node3D = bu["child_node"]
	var parent: Node3D = null
	for nd in wreck["nodes"]:
		if is_instance_valid(nd) and int(nd.get_meta("piece_i", -1)) == int(bu["parent"]): parent = nd
	if not is_instance_valid(child) or not is_instance_valid(parent) or parent == child: return
	child.reparent(parent, true)
	child.set_meta("glued", true)
	# its torn face on the open crack heats with the rest (audit: it stayed dark and kept the wreck warm for good)
	for m in bu.get("child_mats", []): wreck["heat_births"][m] = fx.now
	# the snap spits from the joint that held, not the open crack's lip (audit)
	child.set_meta("snap_site", (bu["glued_at"] as Vector3) - (child.get_meta("piece_cen", Vector3.ZERO) as Vector3))
	if bu["kind"] != "late": return
	fx.later(fx.now + BREAKUP_SNAP_S, _snap.bind(fx, s, wreck, child, bu))


static func _snap(fx, s, wreck: Dictionary, child, bu: Dictionary) -> void:
	if not piece_open(fx, child) or not child.has_meta("glued"): return
	if wreck.get("retired", false): return
	# Artoo on db791b40: the parent may still be on its way when the joint lets go (a long move in to the hex), so the
	# snapped piece's rest is taken from where it would ride to with its parent, not from where it is at the snap
	var disp: Vector3 = bu["snap_disp"]
	var yaw := float(bu["snap_yaw"])
	var pn = child.get_parent()
	if pn is Node3D and (pn as Node3D).has_meta("rest_at"):
		var ra: Vector2 = pn.get_meta("rest_at")
		var rem := wrapf(float(pn.get_meta("rest_yaw")) - heading(pn), -PI, PI)
		var off: Vector3 = child.global_position - (pn as Node3D).global_position
		off.y = 0.0
		var planned: Vector3 = Vector3(ra.x, 0.0, ra.y) + Basis(Vector3.UP, rem) * off
		disp += planned - Vector3(child.global_position.x, 0.0, child.global_position.z)
		yaw += rem
	child.reparent(fx.phys_root, true)
	child.remove_meta("glued")
	var L: float = s.hull.L
	var vel: Vector3 = disp * BREAKUP_K_LIN
	var ang := Vector3(0.0, yaw * BREAKUP_K_ANG, 0.0)
	_set_rest(child, disp, yaw)
	_release_section(fx, wreck, child, vel, ang, bu.get("child_mats", []), L, true, int(bu["child"]), s)
	# Neon's audit (PR 1902, item 12): the chips held in the joint's notch let go with it, thrown slow and settling round
	# the snap like the death's own chips (the leash keeps them in the hex), instead of riding a piece for good
	var site: Vector3 = child.to_global(child.get_meta("snap_site", child.get_meta("tear_site", Vector3.ZERO)))
	for nd in wreck.get("held_chips", []):
		if not is_instance_valid(nd) or nd.is_queued_for_deletion(): continue
		nd.reparent(fx.phys_root, true)
		nd.remove_meta("glued")
		var dw: Vector3 = (nd.global_position - site)
		dw.y = 0.0
		dw = (dw.normalized() if dw.length() > 0.01 else fx.rdir()) * 0.6 + vel.normalized() * 0.4
		dw.y *= 0.25
		wreck["frags"].append(nd)
		wreck["fires"].append({"node": nd, "vel": dw.normalized() * L * fx.rng.randf_range(0.06, 0.12), "ang": fx.rdir() * fx.rng.randf_range(0.8, 1.8),
			"until": fx.now + 8.0, "frag": true, "damp": STORY_FRAG_DAMP, "adamp": 0.35})
	wreck["held_chips"] = []
	for vent: Callable in bu.get("snap_gas", []):
		vent.call()
	# The joint lets go with a vent, released chips and a short warm light at the torn face.
	var p: Vector3 = child.to_global(child.get_meta("snap_site", child.get_meta("tear_site", Vector3.ZERO)))
	if not melting(s):
		# Issue 4135: the joint that held goes off as it lets go, for every faction, soft like the other follow-on seams.
		var snap_bi := int(s.get_meta("death_glued_break", -1))
		var piece_cen := Vector3.ZERO
		var cv: Variant = child.get_meta("piece_cen", Vector3.ZERO)
		if cv is Vector3: piece_cen = cv
		var snap_frame: Transform3D = child.global_transform * Transform3D(Basis.IDENTITY, -piece_cen)
		var snap_p := p
		var job_v: Variant = s.get_meta("cut_job", {})
		if job_v is Dictionary and snap_bi >= 0:
			var jdict := job_v as Dictionary
			var jplan: Dictionary = jdict.get("plan", {})
			var jbrs: Array = jplan.get("breaks", [])
			if snap_bi < jbrs.size():
				var child_pi := int(child.get_meta("piece_i", int(bu.get("child", -1))))
				var jpieces: Array = jdict.get("out", [])
				var child_pc: Dictionary = jpieces[child_pi] if child_pi >= 0 and child_pi < jpieces.size() else {}
				var snap_peers := _seam_peers_for_piece(jbrs[snap_bi], snap_bi, child_pi)
				var snap_peer := int(snap_peers[0]) if not snap_peers.is_empty() else -1
				var surf_at := _sunward_seam_surface_point(s, child_pc, jbrs[snap_bi], snap_peer)
				snap_p = snap_frame * surf_at
		_seam_card(fx, s, snap_p, snap_frame.basis.y.normalized(), str(s.death_tier), SNAP_BLAST_BEAT, snap_frame, child,
			"seam_snap_blast", snap_bi, SNAP_BLAST_LIFE)
	if fx.quality != "low":
		_burn_split_sparks(fx, 10)
	wreck["lights"].append(fx.light_source(child, child.get_meta("snap_site", child.get_meta("tear_site", Vector3.ZERO)), boom_col(s, "rim", FLOOK_W.core(s.faction)), 0.6, 0.3))
	fx.shake(fx.now, 0.12, p)


# Seconds from a main section's release until its torn face is dark (breakup_profile.gd TAIL_S by death tier).
static func _seam_cool(wreck: Dictionary) -> float:
	return float(wreck.get("seam_life", BREAKUP.tail("")))


static func _release_section(fx, wreck: Dictionary, node: Node3D, vel: Vector3, ang: Vector3, mats: Array, L: float, big: bool, index: int, src = null) -> void:
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return
	if node is RigidBody3D:
		fx.wake_physics()
		node.freeze = false
		node.linear_velocity = vel * fx.anim_speed()
		node.angular_velocity = ang * fx.anim_speed()
		fx.later(fx.now + WRECK_PHYS_S, _wreck_leave_physics.bind(fx, wreck, node))
	elif node.has_meta("story_damp"):
		var dmp: float = node.get_meta("story_damp")
		wreck["fires"].append({"node": node, "vel": vel, "ang": ang, "damp": dmp, "adamp": dmp * 0.5})
	else:
		wreck["fires"].append({"node": node, "vel": vel, "ang": ang})
	for mat in mats: wreck["heat_births"][mat] = fx.now
	wreck["cut_events"].append({"section": index, "t": fx.now})
	if wreck.get("organic", false) or fx.quality == "low": return
	if src != null and src.death_tier != "capital" and dsmoke(src) > 0.0 and not (big and fx.death_story):
		# An immediate rigid release can run before all pieces are installed and their vents counted.
		if not wreck.has("gas_vents"):
			fx.later(fx.now, _section_cooldown.bind(fx, wreck, weakref(node), vel, L, src))
		elif wreck["gas_vents"] == 0:
			_section_cooldown(fx, wreck, weakref(node), vel, L, src)
	# The release no longer throws a spark line. Preserve the old direction draws.
	if not big and src != null:
		fx.rng.randf()
		fx.rng.randf()


static func _section_cooldown(fx, wreck: Dictionary, ref: WeakRef, vel: Vector3, L: float, src) -> void:
	if wreck.get("gas_vents", 0) > 0 or wreck.get("cooldown_puff", false) or _sunward_tear(src): return
	var node := ref.get_ref() as Node3D
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return
	wreck["cooldown_puff"] = true
	var frame := node.global_transform * Transform3D(Basis.IDENTITY, -(node.get_meta("piece_cen", Vector3.ZERO) as Vector3))
	gas_puff(fx, src, node.to_global(node.get_meta("tear_site", Vector3.ZERO)), vel.normalized(), fx.now, L * 0.35, 1.1, vel * 0.65, frame)


# Issue 1237 (Neon F7.1): WRECK_PHYS_S after its release a wreck section leaves Jolt (it never slept: no damping) and
# drifts on with the velocity and turn it had, on the effect clock, as the kinematic tiers do. A strained wreck's pieces
# keep their damping. It no longer bounces off a hull it drifts into after that.
static func _wreck_leave_physics(fx, wreck: Dictionary, node) -> void:   # untyped: a piece may be freed before its timer
	if not is_instance_valid(node) or node.is_queued_for_deletion() or not (node is RigidBody3D): return
	var rb := node as RigidBody3D
	if rb.process_mode == Node.PROCESS_MODE_DISABLED: return
	var spd: float = maxf(fx.anim_speed(), 0.01)
	var entry := {"node": rb, "vel": rb.linear_velocity / spd, "ang": rb.angular_velocity / spd}
	# issue 1385 (Neon, PR 1383 F4): a strained piece's damping lives in its story_damp meta (Jolt damping is 0 on it,
	# see _break_up_inner), so it keeps slowing on the effect clock instead of drifting and turning forever
	if rb.has_meta("story_damp"):
		var dmp: float = rb.get_meta("story_damp")
		entry["damp"] = dmp
		entry["adamp"] = dmp * 0.5
	elif rb.linear_damp > 0.0:
		entry["damp"] = rb.linear_damp
		entry["adamp"] = rb.angular_damp
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO
	rb.freeze = true
	rb.disable_mode = CollisionObject3D.DISABLE_MODE_REMOVE
	rb.process_mode = Node.PROCESS_MODE_DISABLED
	wreck["fires"].append(entry)


# Bounded samples from the actual cut, biased to its visible lip. No geometry work
# or unbounded hull scan is added to a death frame.
# `fill` false (issue 3887): with no candidate edge, return no sites rather than `count` piece-centre zeros.
static func _edge_sites(pc: Dictionary, cen: Vector3, view: Vector3, count: int, fill := true) -> PackedVector3Array:
	var src: PackedVector3Array = pc.get("edge", PackedVector3Array())
	if pc.has("lip"): src = pc["lip"]
	elif pc.has("cap"): src = pc["cap"][Mesh.ARRAY_VERTEX]
	if src.is_empty(): src = pc.get("pts", PackedVector3Array())
	var candidates := PackedVector3Array()
	for i in range(0, src.size(), maxi(1, src.size() / 128)):
		if src[i].is_finite(): candidates.append(src[i] - cen)
	if pc.has("split_at") and not pc.has("label_lips") and not candidates.is_empty():
		# A damaged hull's cap also contains old breach outlines. Keep only the
		# new split's band, or a top-facing breach can steal the core/fire sites.
		var axis: Vector3 = pc["split_axis"]
		var at: Vector3 = pc["split_at"] - cen
		var nearest := INF
		for p in candidates: nearest = minf(nearest, absf((p - at).dot(axis)))
		var seam := PackedVector3Array()
		for p in candidates:
			if absf((p - at).dot(axis)) <= nearest + maxf(float(pc["split_width"]), 0.001): seam.append(p)
		candidates = seam
	var sites := PackedVector3Array()
	if candidates.is_empty():
		if fill: sites.resize(count)
		return sites
	for j in count:
		var best := candidates[0]
		var score := -INF
		for p in candidates:
			var spread := INF
			for other in sites: spread = minf(spread, p.distance_to(other))
			var rank := p.dot(view) * (1.0 if j == 0 else 0.35) + (0.0 if j == 0 else spread)
			if rank > score:
				score = rank
				best = p
		sites.append(best)
	return sites


static func _cap_wrecks(fx) -> void:
	var ws: Array = fx.dstate["wrecks"]
	var anchors: Dictionary = fx.dstate.get("anchors", {})
	while ws.size() > 24:
		# Issue 1236: only evict non-blocking wrecks. Rules obstacles can exceed the visual cap.
		var at := -1
		for i in ws.size():
			if not anchors.has(ws[i]["id"]):
				at = i
				break
		if at == -1:
			break
		var w: Dictionary = ws.pop_at(at)
		_free_wreck(fx, w)


static func _free_wreck(fx, w: Dictionary) -> void:
	w["retired"] = true   # issue 4135: a late snap or chip of this wreck stops here (_snap)
	if w.get("fate", "") == "clear":
		for b in _plates_of(fx, int(w.get("gen", -2))):
			fx.dstate.get("debris_awake", {}).erase(b)
			_park_plate(fx, b)
	for l in w["lights"]:
		l["on"] = false
	for n in w.get("frags", []):
		if is_instance_valid(n):
			fx.release_attached(n)
			(n as Node).queue_free()
	for n in w["nodes"]:
		if is_instance_valid(n):
			fx.release_attached(n)
			for card in _split_gas_cards(n):
				_return_split_gas(fx, weakref(card), int(card.get_meta("pic_gen")))
			(n as Node).queue_free()


static func clear_wreck(fx, id: String) -> void:
	fx.dstate.get("anchors", {}).erase(id)
	_drop_riser_mark(fx, id)
	var ws: Array = fx.dstate["wrecks"]
	var keep: Array = []
	for w in ws:
		if w["id"] == id:
			_free_wreck(fx, w)
		else:
			keep.append(w)
	fx.dstate["wrecks"] = keep


# ---------------------------------------------------------------- wrecks that stay and wrecks that go (issue 4135)
# Ryan's pick 2A: a wreck that blocks its hex stays for the battle ("hulk"); any other is gone CLEAR_LIFE_S after the split
# ("clear"), so an open hex looks open. The rules decide which, through the anchor the battle lays before the death
# (anchor_wreck, on the rules "wreck" event): a cruiser or bigger that will not rise leaves one, while frigates,
# destroyers, Eclipse hulls that will rise and deaths on a hex that cannot hold a wreck leave none.
# A clear wreck is never shrunk and never removed by ship id. It retires by its own dictionary, stamped with the death
# that made it (death_gen), so nothing it leaves behind can touch a ship that rose or a later wreck with the same id.

static func _next_gen(fx) -> int:
	var gen := int(fx.dstate.get("death_gen", 0)) + 1
	fx.dstate["death_gen"] = gen
	return gen


static func _set_fate(fx, s, wreck: Dictionary) -> void:
	var anchored: bool = fx.dstate.get("anchors", {}).has(s.id)
	# checks only: a fixture with no battle can ask for the permanent wreck without its hex leash
	wreck["fate"] = str(fx.dstate.get("wreck_fate_force", "hulk" if anchored else "clear"))
	wreck["gen"] = int(s.get_meta("death_gen", -1))
	wreck["seam_life"] = BREAKUP.tail(str(s.death_tier))
	wreck["faction"] = s.faction
	if wreck["fate"] == "clear": _watch_riser(fx, s)


# A clear wreck's piece says when its last late beat may start, so every late callback can ask the piece it rides.
static func _mark_last_beat(wreck: Dictionary, node: Node3D) -> void:
	if wreck["fate"] == "clear": node.set_meta(&"last_beat", float(wreck["t0"]) + BREAKUP.CLEAR_LAST_S)


# False once a wreck piece is gone, or so close to going that a blast, ember or twitch on it would be cut off.
static func piece_open(fx, node) -> bool:
	return is_instance_valid(node) and not node.is_queued_for_deletion() \
		and float(fx.now) <= float(node.get_meta(&"last_beat", INF))


static func _age_clear_wrecks(fx) -> void:
	var ws: Array = fx.dstate["wrecks"]
	for i in range(ws.size() - 1, -1, -1):
		var w: Dictionary = ws[i]
		if w.get("fate", "") != "clear": continue
		var age: float = fx.now - float(w["t0"])
		if age >= BREAKUP.CLEAR_LIFE_S:
			ws.remove_at(i)
			_free_wreck(fx, w)
		elif age >= BREAKUP.CLEAR_FADE_S:
			if not w.has("fading"): w["fading"] = _dissolving_parts(fx, w)
			var shown := 1.0 - smoothstep(BREAKUP.CLEAR_FADE_S, BREAKUP.CLEAR_LIFE_S, age)
			for mi in w["fading"]:
				if is_instance_valid(mi): _fade_part(mi, shown)
			# A plate can change owners between ticks. Only the hull and chips belong in the cached list.
			for b in _plates_of(fx, int(w["gen"])):
				_fade_part(b.get_node("mesh"), shown)


static func _fade_part(mi: MeshInstance3D, shown: float) -> void:
	mi.transparency = 1.0 - shown
	if shown < 0.5: mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# Every hull part and chip of a clear wreck at the moment it starts to dissolve. The fade is the engine's
# own per-part transparency, set on these parts only: live hulls keep their opaque shader and early depth test, and no
# shader is added. Each main part first lays down its own depth (_depth_prime), so the plating fades as one skin and the
# decks behind it do not show through.
static func _dissolving_parts(fx, w: Dictionary) -> Array:
	var out: Array = []
	for nd in w["nodes"] + w.get("frags", []):
		if is_instance_valid(nd): _collect_skins(nd, out)
	if fx.quality != "low":
		for mi: MeshInstance3D in out: _depth_prime(fx, mi)
	return out


static func _collect_skins(node: Node, out: Array) -> void:
	for ch in node.get_children():
		if ch.has_meta(&"wreck_skin") and not out.has(ch): out.append(ch)
		_collect_skins(ch, out)


# The torn-face shader draws it, as good as clear: it always writes depth (depth_draw_always, the same as before on a solid
# face), so the dissolve needs no shader or material kind of its own.
static func _depth_prime(fx, part: MeshInstance3D) -> void:
	var m: ShaderMaterial = fx.dstate.get("depth_prime")
	if m == null:
		m = _slag_material({})
		m.render_priority = -1
		fx.dstate["depth_prime"] = m
	var mi := MeshInstance3D.new()
	mi.name = &"fx_depth_prime"
	mi.mesh = part.mesh
	mi.material_override = m
	mi.transparency = 0.999
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	part.add_child(mi)


# ---- the Eclipse's "rises next round" marker
# An Eclipse hull the Legion will reassemble leaves a clear wreck, so its hex shows a quiet violet ring with the words until
# it is back. The rules own the answer: kill.rises when the caller passes it, else the battle's own unit row (dead, with a
# rising round), read again every RISER_POLL_S so a rise the rules call off takes the marker with it. The marker goes the
# moment the ship is cleared to reassemble (clear_wreck), leaves the effects or the encounter resets.
const RISER_TEXT := "Rises next round"
const RISER_POLL_S := 0.25
const RISER_PULSE_S := 2.4
const RISER_RING := 5.2   # the ring's radius in world units: inside a hex (10 to its corner), outside a frigate's beam


# Both encounter exits discard the marks table before reset parks debris. Each entry owns its visual so dropping
# the table also queues the node for deletion, even on a parked stage that will never step again.
class RiserMark extends RefCounted:
	var ship
	var gen: int
	var at: Vector3
	var node: Node3D
	var next: float
	var born: float

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and is_instance_valid(node): node.queue_free()


static func _watch_riser(fx, s) -> void:
	if s.faction != "eclipse" or s.squadron or not is_instance_valid(s.root): return
	_drop_riser_mark(fx, s.id)
	var marks: Dictionary = fx.dstate.get_or_add("riser_marks", {})
	var mark := RiserMark.new()
	mark.ship = s
	mark.gen = int(s.get_meta("death_gen", -1))
	mark.at = s.root.global_position
	mark.next = fx.now
	marks[s.id] = mark


# 1: it will rise. 0: it will not. -1: the battle has not played this death into its view yet.
static func _riser_answer(fx, s) -> int:
	var kill: Dictionary = s.get_meta("death_kill", {})
	if kill.has("rises"): return int(bool(kill["rises"]))
	var host: Node = fx.get_parent()
	var rows: Variant = host.get("VU") if host != null else null
	if not (rows is Dictionary): return 0
	var row: Variant = rows.get(s.id)
	if not (row is Dictionary) or row.get("dead") != true: return -1
	return int(row.get("rising") != null)


static func _update_riser_marks(fx) -> void:
	var marks: Dictionary = fx.dstate.get("riser_marks", {})
	for id in marks.keys():
		var mark: RiserMark = marks[id]
		var s = mark.ship
		if not is_same(fx.ships.get(id), s) or not s.dead or int(s.get_meta("death_gen", -1)) != mark.gen:
			_drop_riser_mark(fx, id)
			continue
		if fx.now >= mark.next:
			mark.next = fx.now + RISER_POLL_S
			var answer := _riser_answer(fx, s)
			if answer == 0:
				_drop_riser_mark(fx, id)
				continue
			if answer == 1 and not is_instance_valid(mark.node):
				mark.node = _riser_mark(fx, mark.at)
				mark.born = fx.now
		var node := mark.node
		if not is_instance_valid(node): continue
		var age: float = fx.now - mark.born
		var glow := 0.85
		if not fx.reduce_motion and not fx.reduce_flashing: glow = 0.75 + 0.25 * sin(TAU * age / RISER_PULSE_S)
		glow *= smoothstep(0.0, 0.5, age)
		(node.get_meta(&"ring_mat") as ShaderMaterial).set_shader_parameter("fade", glow)
		(node.get_node("words") as Label3D).modulate.a = glow


static func _riser_mark(fx, at: Vector3) -> Node3D:
	# loaded, not preloaded: every preload here is hashed into the cut cache's key, and a line colour is no part of a cut
	var lines: GDScript = load("res://render/line_style.gd")
	var violet := FLOOK_W.core("eclipse")
	var node := Node3D.new()
	node.name = "fx_riser_mark"
	fx.phys_root.add_child(node)
	node.global_position = Vector3(at.x, 0.12 * fx.unit, at.z)
	var mat: ShaderMaterial = lines.mark_material(Color(violet.r, violet.g, violet.b, 0.95))
	node.set_meta(&"ring_mat", mat)
	for share: float in [1.0, 0.62]:
		var ring := MeshInstance3D.new()
		ring.mesh = lines.mark_ring(RISER_RING * fx.unit * share, 48)
		ring.material_override = mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(ring)
	var words := Label3D.new()
	words.name = "words"
	words.text = RISER_TEXT
	words.font_size = 34
	words.outline_size = 12
	words.pixel_size = 0.0005
	words.fixed_size = true
	words.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	words.no_depth_test = true
	words.modulate = violet.lerp(Color.WHITE, 0.35)
	words.outline_modulate = Color(0.04, 0.02, 0.07, 0.9)
	words.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	words.render_priority = 2
	words.position = Vector3(0.0, 0.3, -RISER_RING) * fx.unit
	node.add_child(words)
	return node


static func _drop_riser_mark(fx, id: String) -> void:
	var marks: Dictionary = fx.dstate.get("riser_marks", {})
	marks.erase(id)


# A new heat reaches the material only when it has moved by HEAT_STEP or has just reached its end.
static func _send_heat(sent: Dictionary, m: ShaderMaterial, uniform: StringName, v: float) -> void:
	var was: float = sent.get(m, -1.0)
	if v == was or (absf(v - was) < HEAT_STEP and v > 0.0 and v < 1.0): return
	sent[m] = v
	m.set_shader_parameter(uniform, v)


static func update(fx, dt: float) -> void:
	if not fx.dstate.has("wrecks"):
		return
	_age_clear_wrecks(fx)
	if fx.dstate.has("riser_marks"): _update_riser_marks(fx)
	# issue 1236: a blocking wreck's new pieces are measured where they were made, before anything below moves them
	_leash_mark(fx)
	for id in fx.ships:
		var ship = fx.ships[id]
		if ship.dead and not ship.death_fx_done: _update_dying(fx, ship)
	if fx.dstate.has("rupture_links") or fx.dstate.has("rupture_hull_links") or fx.dstate.has("rupture_pocket_queue"):
		RUPTURE.update(fx)
	_settle_debris(fx)
	_debris_speed(fx)
	var speed: float = maxf(fx.anim_speed(), 0.01)
	for w in fx.dstate["wrecks"]:
		if w.get("settled", false): continue
		var prev: float = float(w.get("speed", 1.0))
		var ratio := speed / prev
		for nd in w["nodes"]:
			if not is_instance_valid(nd) or not nd is RigidBody3D or nd.freeze or nd.sleeping: continue
			var f := ratio
			var fa := ratio
			if nd.has_meta("story_damp"):
				# issue 1077 (prototype): a strained wreck's physics pieces slow and settle where it broke
				var dmp: float = nd.get_meta("story_damp")
				f *= exp(-dmp * dt)
				fa *= exp(-dmp * 0.5 * dt)
			if f != 1.0: nd.linear_velocity *= f
			if fa != 1.0: nd.angular_velocity *= fa
		w["speed"] = speed
		var age: float = fx.now - float(w["t0"])
		# A torn face holds full heat, drops to an ember and then cools over a long tail (breakup_profile.gd seam_heat). The
		# cold opaque cap remains.
		# Issue 484 profiling: a wreck now has up to a dozen glowing faces and its scorched plating, so faces are looked at
		# 15 times a second, not every frame, and a wreck that has gone cold is never visited again. Issue 4135: a face is
		# only written when its heat has moved by HEAT_STEP, so a tail four times as long costs about as many writes.
		var clear_at: float = float(w["t0"]) + BREAKUP.CLEAR_LIFE_S if w.get("fate", "") == "clear" else INF
		var cool_t: float = minf(float(w.get("cool", WRECK_COOL)), clear_at - float(w["t0"]))
		if not bool(w.get("cold", false)) and fx.now >= float(w.get("heat_next", -INF)):
			w["heat_next"] = fx.now + 1.0 / 15.0
			var births: Dictionary = w.get("heat_births", {})
			var lives: Dictionary = w.get("heat_life", {})
			var sent: Dictionary = w.get_or_add("heat_sent", {})
			var scorch_sent: Dictionary = w.get_or_add("scorch_sent", {})
			var profile := BREAKUP.of(str(w.get("faction", "")))
			var any_warm := false
			var seam_t := _seam_cool(w)
			for m in w["mats"]:
				var birth: float = births.get(m, INF)
				var heat := 0.0
				if birth != INF:
					# a clear wreck's faces all reach the end of their tail as it goes, however late each let go
					heat = BREAKUP.seam_heat(fx.now - birth, profile, minf(float(lives.get(m, seam_t)), clear_at - birth))
				_send_heat(sent, m, &"heat", heat)
				if heat > 0.0 or birth == INF: any_warm = true
			var scorch_heat := clampf(1.0 - age / cool_t, 0.0, 1.0)
			for m in w.get("scorch_mats", []):
				_send_heat(scorch_sent, m, &"fx_scorch_heat", scorch_heat)
			# cold for good once every face has cooled and nothing is still waiting for its release
			if not any_warm and scorch_heat == 0.0 and age > 1.0: w["cold"] = true
		_step_wreck_fires(w["fires"], fx.now, age, dt)
		if not w["lights"].is_empty():
			var gate := exp(-maxf(age, 0.0) / 3.5) * (1.0 - smoothstep(WRECK_SETTLE_AGE - 1.5, WRECK_SETTLE_AGE, age))
			if clear_at < INF: gate *= 1.0 - smoothstep(BREAKUP.CLEAR_FADE_S, BREAKUP.CLEAR_LIFE_S, age)
			for l in w["lights"]:
				l["base"] = 0.7 * gate
				if gate == 0.0: l["on"] = false
			if gate == 0.0: w["lights"].clear()
	# issue 1236: a wreck that blocks its hex stays in it
	_leash(fx, dt)
	# issue 3887: cards pinned to drifting wreck sockets (tether looms, late arcs) and cards riding one piece follow them
	if fx.dstate.has("death_links"): MERIDIAN.update_links(fx)


static func _step_wreck_fires(fires: Array, now: float, age: float, dt: float) -> void:
	# Compact in place, retaining the order of the remaining movement entries.
	var keep := 0
	for f in fires:
		var until: float = f.get("until", INF)
		if f.has("mat"):
			var gate := exp(-maxf(age, 0.0) / maxf(float(f.get("cool", 3.5)), 0.01))
			if now >= until or gate < 0.001:
				(f["mat"] as ShaderMaterial).set_shader_parameter("gate", 0.0)
				continue
			(f["mat"] as ShaderMaterial).set_shader_parameter("gate", gate)
		else:
			var n = f.get("node")
			if now >= until or not is_instance_valid(n): continue
			var v: Vector3 = f["vel"]
			var a: Vector3 = f["ang"]
			if until == INF and age > WRECK_SETTLE_AGE and v.length_squared() < WRECK_REST_SPEED_SQ and a.length_squared() < WRECK_REST_SPIN_SQ:
				continue
			if f.has("damp"):
				# issue 1077 (prototype): a strained wreck's pieces slow and settle where it broke
				v *= exp(-float(f["damp"]) * dt)
				a *= exp(-float(f["adamp"]) * dt)
				f["vel"] = v
				f["ang"] = a
			n.global_position += v * dt
			if a.length_squared() > 1e-10:
				n.global_rotate(a.normalized(), a.length() * dt)
		fires[keep] = f
		keep += 1
	if keep < fires.size(): fires.resize(keep)


# ---------------------------------------------------------------- wrecks that block their hex (issue 1236)
# The rules turn a dead cruiser or capital's hex into a wreck that blocks movement and fire (rules "wreck" event). The
# battle anchors that death here, so its pieces, fragments and plates come to rest inside the hex instead of drifting
# across the board. A piece's middle brakes from LEASH_SOFT of its rest limit and never drifts past it; a piece past it
# (a long hull overhangs its hex) is drawn back in, and nothing is ever farther out than where it was born or the rest
# radius. The rest radius (0.8 of the hex radius) is inside the hex's flat edges (0.87).
# Ryan, Nov 20 00:45 UTC (option 1 on 1236): a dreadnought's wreck sits inside its one hex, done by shrinking the wreck.
# Nov 22 he saw it and called it bad, then saw the next try (the biggest piece drawn to the hex centre, the rest
# crumbling) fold one half into the other and called that cheesy and broken. Now the hull's main pieces are never pulled,
# shrunk or removed: they part as they broke and MAIN_BRAKE brings them to rest close together, as in the approved
# one-crack death (issue 1077); on a cruiser or capital they overlap the next hexes, which the rules do not block. The
# small fragments and thrown plates still settle inside the hex (LEASH_*).
const LEASH_SOFT := 0.6        # share of the rest limit where a piece's brake starts
const LEASH_BRAKE := 4.0       # per second, the brake at the rest limit (it ramps up from zero at LEASH_SOFT)
const LEASH_PULL := 1.5        # per second: a piece past its rest limit comes back in at this share of the gap
const LEASH_SHRINK_FROM := 1.5 # seconds after the break: the fragments start to draw in
const MAIN_BRAKE := 1.2        # per second: the hull's main pieces slow to rest where they parted (a part speed of v stops in about v / 1.2)
const LEASH_SETTLED := 5.5     # seconds after the break: each fragment is held hard inside the rest radius
const WRECK_SETTLE_AGE := LEASH_SETTLED + 8.0
const WRECK_REST_SPEED_SQ := 0.01 * 0.01     # world units per effect second
const WRECK_REST_SPIN_SQ := 0.005 * 0.005    # radians per effect second


# The battle calls this on the rules "wreck" event, before the death plays. radius: the hex's rest radius in world units.
static func anchor_wreck(fx, id: String, centre: Vector3, radius: float) -> void:
	if not fx.dstate.has("anchors"): fx.dstate["anchors"] = {}
	fx.dstate["anchors"][id] = {"c": centre, "r": radius}


# how many pieces of a ship's wreck are still on the board (the battle's fallback hull when a death left none)
static func wreck_pieces(fx, id: String) -> int:
	var n := 0
	for w in fx.dstate.get("wrecks", []):
		if w["id"] != id: continue
		for nd in w["nodes"]:
			if is_instance_valid(nd) and not nd.is_queued_for_deletion(): n += 1
	return n


# every piece of an anchored wreck: its main pieces, its fragments and the plates it threw
static func leashed_nodes(fx, id: String, main_only := false) -> Array:
	var out: Array = []
	for w in fx.dstate.get("wrecks", []):
		if w["id"] != id: continue
		for nd in w["nodes"] + ([] if main_only else w.get("frags", [])):
			if is_instance_valid(nd): out.append(nd)
	if main_only: return out
	for b in fx.dstate.get("debris", []):
		if is_instance_valid(b) and b.visible and _debris_leash(b) == id: out.append(b)
	return out


static func _debris_leash(body: RigidBody3D) -> String:
	return body.get_meta("debris_piece", {}).get("leash", "")


static func _moving_plate(b) -> bool:
	return is_instance_valid(b) and b.visible and not b.freeze and not b.sleeping


static func _leash_mark(fx) -> void:
	var anchors: Dictionary = fx.dstate.get("anchors", {})
	if anchors.is_empty(): return
	for w in fx.dstate["wrecks"]:
		if w.get("settled", false): continue
		var an = anchors.get(w["id"])
		if an == null: continue
		for nd in w["nodes"]:
			if is_instance_valid(nd): _born(nd, an)
		for nd in w.get("frags", []):
			if is_instance_valid(nd): _born(nd, an)
	# New plates are marked at birth. The awake list also picks up plates knocked back into motion by Jolt.
	for b in fx.dstate.get("debris_awake", {}):
		if not _moving_plate(b) or b.has_meta("leash_born"): continue
		var an = anchors.get(_debris_leash(b))
		if an != null: _born(b, an)


static func _leash(fx, dt: float) -> void:
	if dt <= 0.0: return
	var anchors: Dictionary = fx.dstate.get("anchors", {})
	# Ryan, Nov 22 (third look): the hull's main pieces are never pulled, shrunk or removed. They part as they broke and a
	# brake brings them to rest close together where they are (MAIN_BRAKE), so nothing slides into anything. Issue 1236
	# round 4: a planned breakup's pieces are steered to their rest spots (_steer) anchored or not; any other main piece
	# brakes early only on an anchored wreck. Unanchored pieces and hulks keep their parting or drift before braking.
	var brake := exp(-MAIN_BRAKE * dt)
	var abrake := exp(-MAIN_BRAKE * 0.5 * dt)   # Artoo on PR 1737: the halves stop turning too, a little slower
	for w in fx.dstate["wrecks"]:
		if w.get("settled", false): continue
		var an = anchors.get(w["id"])
		var age: float = fx.now - float(w["t0"])
		var drawing := age >= LEASH_SHRINK_FROM
		var braking := an != null or age >= LEASH_SETTLED
		for f in w["fires"]:
			if not f.has("vel"): continue
			if (f["node"] as Node).has_meta("rest_at"):
				var st := _steer(f["node"], fx.now)
				f["vel"] = st[0]
				var fa: Vector3 = f.get("ang", Vector3.ZERO)
				f["ang"] = Vector3(fa.x * abrake, st[1], fa.z * abrake)
				continue
			if w["nodes"].has(f["node"]):
				if not braking: continue
				f["vel"] = (f["vel"] as Vector3) * brake
				if f.has("ang"): f["ang"] = (f["ang"] as Vector3) * abrake
			elif an != null:
				f["vel"] = _leash_vel(f["node"], f["vel"], an, dt, drawing)
		var bodies_at_rest := true
		for nd in w["nodes"]:
			if is_instance_valid(nd) and nd is RigidBody3D and not nd.freeze and not nd.sleeping:
				bodies_at_rest = false
				var rb := nd as RigidBody3D
				if rb.has_meta("rest_at"):
					var st := _steer(rb, fx.now)
					var spd: float = fx.anim_speed()
					rb.linear_velocity = (st[0] as Vector3) * spd
					rb.angular_velocity = Vector3(rb.angular_velocity.x * abrake, float(st[1]) * spd, rb.angular_velocity.z * abrake)
				elif braking:
					rb.linear_velocity *= brake
					rb.angular_velocity *= abrake
		for nd in w.get("frags", []):
			if not is_instance_valid(nd): continue
			if nd is RigidBody3D and not nd.freeze:
				if nd.sleeping: continue
				bodies_at_rest = false
				if an != null: nd.linear_velocity = _leash_vel(nd, nd.linear_velocity, an, dt, drawing)
			# The small fragments still settle inside the hex, as the thrown plates do.
			if an != null:
				_leash_clamp(nd, an, _rest_limit(nd, an, true) if age >= LEASH_SETTLED else -1.0)
		if age > WRECK_SETTLE_AGE and bodies_at_rest and w["fires"].is_empty() and w.get("cold", false):
			w["settled"] = true
	# Pooled plates have their own lifetime. A hull can knock one awake long after its wreck has settled.
	if anchors.is_empty(): return
	for b in fx.dstate.get("debris_awake", {}):
		if not _moving_plate(b): continue
		var an = anchors.get(_debris_leash(b))
		if an == null: continue
		b.linear_velocity = _leash_vel(b, b.linear_velocity, an, dt)
		_leash_clamp(b, an)


# issue 1236 round 4: a planned piece's drift and turn rate toward its rest spot and heading (_set_rest)
static func _steer(nd: Node3D, now: float) -> Array:
	var to: Vector2 = (nd.get_meta("rest_at") as Vector2) - Vector2(nd.global_position.x, nd.global_position.z)
	var dyaw := wrapf(float(nd.get_meta("rest_yaw")) - heading(nd), -PI, PI)
	# Spend more of the same travel at ignition, without changing the rest spot or turn rate.
	var kick_age := now - float(nd.get_meta("opening_kick_at", -INF))
	var kick := lerpf(3.2, 1.0, smoothstep(0.0, 0.24, kick_age))
	return [Vector3(to.x, 0.0, to.y) * (BREAKUP_K_LIN * kick), dyaw * BREAKUP_K_ANG]


# where a piece is, for the leash: the middle of its mesh's box (a piece's origin is the mean of its points, which on a
# lopsided chunk of hull can sit far from what the eye reads as the piece), else its origin
static func leash_centre(nd: Node3D) -> Vector3:
	if not nd.has_meta("leash_offset"): _cache_leash_geometry(nd)
	return nd.global_transform * (nd.get_meta("leash_offset") as Vector3)


# how far the piece reaches from its middle as drawn now, as it turns about the vertical: the farthest point of its real
# mesh from its box middle on the board plane (measured once, unscaled, and kept on the piece; the drift brake uses half the box's longest side until then)
static func leash_half(nd: Node3D) -> float:
	if not nd.has_meta("leash_offset"): _cache_leash_geometry(nd)
	var extent: Vector2 = nd.get_meta("leash_extent")   # half the box's longest side, and the mesh scale
	return float(nd.get_meta("leash_rad", extent.x)) * extent.y


static func _cache_leash_geometry(nd: Node3D) -> void:
	for ch in nd.get_children():
		if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null:
			var mi := ch as MeshInstance3D
			var box := mi.mesh.get_aabb()
			var sz := box.size
			nd.set_meta("leash_offset", mi.transform * box.get_center())
			nd.set_meta("leash_extent", Vector2(0.5 * maxf(sz.x, maxf(sz.y, sz.z)), mi.transform.basis.get_scale().x))
			return
	nd.set_meta("leash_offset", Vector3.ZERO)
	nd.set_meta("leash_extent", Vector2.ZERO)


# measure a piece's real reach once (leash_half); a big piece's faces are read only when its wreck starts to draw in
static func _measure_reach(nd: Node3D) -> void:
	if nd.has_meta("leash_rad"): return
	# issue 1395: the cut's worker already measured it from the piece's own vertex arrays (_piece_reach)
	if nd.has_meta("reach_pre"):
		nd.set_meta("leash_rad", float(nd.get_meta("reach_pre")))
		return
	for ch in nd.get_children():
		if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null:
			var mi := ch as MeshInstance3D
			var mid: Vector3 = mi.mesh.get_aabb().get_center()
			var far := 0.0
			# on the board plane: a big hull's pieces turn mostly about the vertical (issue 461), so their height does not
			# reach across the hex
			for v in mi.mesh.get_faces(): far = maxf(far, (v.x - mid.x) * (v.x - mid.x) + (v.z - mid.z) * (v.z - mid.z))
			nd.set_meta("leash_rad", sqrt(far))   # in the mesh's own units; leash_half scales it as drawn
			return
	nd.set_meta("leash_rad", 0.0)


# how far from the hex centre a piece may ever be: where it was born when that is past the rest radius, else the radius
static func _born(nd: Node3D, an: Dictionary) -> float:
	if nd.has_meta("leash_born"): return float(nd.get_meta("leash_born"))
	var off: Vector3 = leash_centre(nd) - (an["c"] as Vector3)
	off.y = 0.0
	var lim := maxf(float(an["r"]), off.length())
	nd.set_meta("leash_born", lim)
	nd.set_meta("leash_off0", off.length())
	return lim


# where a piece's middle rests: its whole footprint inside the rest radius (whole), or for the drift brake no nearer
# the centre than half the radius, so a big piece still too large for it is not dragged onto its neighbours (drawing
# the wreck together makes it fit)
static func _rest_limit(nd: Node3D, an: Dictionary, whole := false) -> float:
	var lim := float(an["r"]) - leash_half(nd)
	return maxf(0.0, lim) if whole else maxf(float(an["r"]) * 0.5, lim)


static func _leash_vel(nd: Node3D, v: Vector3, an: Dictionary, dt: float, whole := false) -> Vector3:
	var off: Vector3 = leash_centre(nd) - (an["c"] as Vector3)
	off.y = 0.0
	_born(nd, an)
	var lim := _rest_limit(nd, an, whole)
	var d := off.length()
	var soft := lim * LEASH_SOFT
	if d <= soft: return v
	v *= exp(-LEASH_BRAKE * clampf((d - soft) / maxf(lim - soft, 0.001), 0.0, 1.0) * dt)
	if d >= lim:
		var n := off / d
		var out := v.x * n.x + v.z * n.z
		# no outward drift at the rest radius; past it, back in at LEASH_PULL of the gap a second
		v -= n * (out + (d - lim) * LEASH_PULL)
	return v


static func _leash_clamp(nd: Node3D, an: Dictionary, hard := -1.0) -> void:
	var c: Vector3 = an["c"]
	var off: Vector3 = leash_centre(nd) - c
	off.y = 0.0
	var lim := _born(nd, an) if hard < 0.0 else hard
	if off.length() > lim:
		var back := off - off.normalized() * lim
		nd.global_position -= back
