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
const CUT_TYPES := preload("res://fx/fx_death_cut_types.gd")   # issue 4249: CutWork, CutAbort and the cap roles
const PLAN := preload("res://fx/fx_death_plan_math.gd")   # issue 4249: the fracture plan's point functions
const SECTION := preload("res://fx/fx_death_section.gd")   # issue 4249: section fit, kit and UV charts
const PEEL := preload("res://fx/fx_death_peel.gd")   # issue 4249: the Sunward peel and carve geometry
const CAPS := preload("res://fx/fx_death_caps.gd")   # issue 4253: the seal and cap geometry
const TEARS := preload("res://fx/fx_death_tears.gd")   # issue 4253: open-bay polish, end-cap breach, Sunward label damage
const LEASH := preload("res://fx/fx_death_leash.gd")   # issue 4253: the wreck leash that brings pieces to rest
const BREAKUP := preload("res://fx/breakup_profile.gd")   # issue 4135: how each faction's hull comes apart, as data
const UPLOAD_GATE := preload("res://fx/fx_upload_gate.gd")   # issue 4313: a frame's share of worker mesh uploads
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: cut keys hash the faction stem
const STAGE_IN := preload("res://render/stage_in.gd")
const RENDER_LOOK := preload("res://render/look.gd")
const DEATH_AUDIO := preload("res://audio/death_audio.gd")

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
const DEBRIS_REST_S := 3.5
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
# Issue 4249: the cut types live in fx_death_cut_types.gd; these keep DEATH.CAP_*, DEATH.CutWork and the rest.
const CAP_METAL := CUT_TYPES.CAP_METAL
const CAP_GLASS := CUT_TYPES.CAP_GLASS
const CAP_FLESH := CUT_TYPES.CAP_FLESH
const CAP_LIP := CUT_TYPES.CAP_LIP
const CAP_LIP_INSET := CUT_TYPES.CAP_LIP_INSET
const CAP_RIB := CUT_TYPES.CAP_RIB
const CAP_DECK := CUT_TYPES.CAP_DECK
const CAP_WALL := CUT_TYPES.CAP_WALL
const CAP_MACHINERY := CUT_TYPES.CAP_MACHINERY
const CAP_CORE := CUT_TYPES.CAP_CORE

# Issue 462 (docs/playbooks/deaths_and_hits.md, "A death in three beats"): times are seconds from the killing blow.
# A cruiser: the tell to 1.38 (lights die, engines flare and go black, a tear opens from the hit side with three chain
# blasts walking along it), the break at 1.38, the core flash 0.28 later at the torn face, then ten secondaries on the
# two halves and cooling faces. A capital: the tell to 2.0 with five chain blasts and a shudder, three pieces, a bigger
# core, ten secondaries and 14 s of coals. Small hulls break at 0.92 s and destroyers at
# 1.12 s, after one or two small pops (issue 4382), and cool one chunk for six seconds (issue 463).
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
		if organic and not big:
			# A small Chorus hull: a short swell, then the skin gives (issue 4471: on a timeline so the kill camera can wait for it).
			cut = 0.35
			end = 0.95
			cool = 6.0
		elif not big:
			# Issue 4382 (Playtest 8 note 038): at 0.72 s the hull popped before the hit had read. The vent still starts on
			# the killing frame, then one or two small pops walk the plating (_small_chain) before the break.
			vent = 0.0
			if tier == "destroyer":
				cut = 1.12
				end = 1.48
				chain = [0.46, 0.80]
			else:
				cut = 0.92
				end = 1.24
				chain = [0.42]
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
const STAGING_UNITS_PER_PIXEL := CUT_TYPES.STAGING_UNITS_PER_PIXEL   # one pixel at the staging camera (fx_death_cut_types.gd)
# The one scale table's death core flash (issue 710, R247; docs/playbooks/scale.md), pixels at the staging camera.
const CORE_FLASH_PX := {"small": 216.0, "destroyer": 255.0, "cruiser": 185.0, "capital": 423.0}
# Minimum core card scale on a 1080-line view. The card floor is after the
# atlas calibration, so that divisor cannot shrink the far shot below the intended read.
const CORE_READ_PX := {"small": 112.0, "destroyer": 135.0, "cruiser": 104.0, "capital": 330.0}
const REACTOR_FLASH_SCALE := 0.42   # R466: keep the capital's hot card small

# Issue 354: where the visible gas starts inside the baked vent picture. Its lower edge (the root the gas vents from) sat
# 0.40 of the picture height from the centre in the old crop. In the damage_vent cell (issue 4602) frame 0 runs down to
# row 0.93, so its flat foot stands 0.03 of the picture under the plating, where the hull and the soft edge hide it. The
# directional flip puts that lower edge at the +up end of the quad, so a picture whose root is on the plating has its
# centre 0.40 of its height along the surface normal from that plating. The old fixed share of the ship's length (0.42 of
# 0.85 L) offset the picture centre, and the gas root was another 0.40 of the picture height further out, so the gas
# floated off the hull. A new bake must redo this number (and explosion_alignment_4183_check, which holds its own copy).
# The shader slides the picture by it (root_shift, issue 4183), so the picture's origin is the root itself.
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
uniform bool cap_shade = false; // issue 4256: Eclipse shade composite, not metal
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
		// Issue 4256: an Eclipse torn face is its shade composite: dull, almost no metal sheen
		if (cap_shade) { METALLIC *= 0.15; ROUGHNESS = mix(ROUGHNESS, 0.84, 0.4); }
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


# The stock picture a baked kind draws. Every vent plays the 4K damage_vent bake whatever its band (issue 4602): the vent in
# each band's own folder is a small dome in a padded cell, only 72 x 113 px of it in the small band.
static func atlas_path(kind: String, band: String, channel: String) -> String:
	return DAMAGE_PLUME.ATLAS + channel + ".png" if kind == "vent" else ATLAS_DIR + band + "/" + kind + "_" + channel + ".png"


# The part of the cell that picture is framed in. The flash and cool simulations fill about a fifth of their padded cell:
# sampling all of it made a nominal 70 pixel core just 13 pixels wide. The vent bake fills its own.
static func atlas_crop(kind: String) -> Vector4:
	return Vector4(0.0, 0.0, 1.0, 1.0) if kind == "vent" else Vector4(0.38, 0.38, 0.24, 0.24)


# Load once per FX session. No image decode or shader compilation on a death frame. A vent takes the weapon shader, which every
# battle has ready: it alone knows how to draw a jet seen from its end (issue 4602).
static func flipbook_material(fx, kind: String, band := "capital") -> ShaderMaterial:
	var rel := "death/" + band + "/" + kind + "_"
	var weapons: GDScript = load("res://fx/fx_weapons.gd")
	if route_texture(fx, rel + "color.png") != null:
		return route_material(fx, weapons._weapon_shader_code(fx) if kind == "vent" else SH.DEATH_FLIPBOOK, rel)
	var m: ShaderMaterial = fx.mat(SH.DEATH_FLIPBOOK, 2, "#define COMPAT\n" if fx.compat else "", "flipbook " + band + "/" + kind)
	if kind == "vent":
		m.shader = weapons._weapon_shader(fx)
	for key in ["color", "flow", "thickness"]:
		var path := atlas_path(kind, band, key)
		var textures: Dictionary = fx.dstate.get("death_atlases", {})
		if not textures.has(path): textures[path] = load(path)
		fx.dstate["death_atlases"] = textures
		m.set_shader_parameter({"color": "atlas", "flow": "motion", "thickness": "thickness"}[key], textures[path])
	m.set_shader_parameter("atlas_rect", atlas_crop(kind))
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
	# Issue 4579 (DEATH-SMOKE-LAYER-AUDIT): Meridian warships break by electric arc discharge, never grey soot vents in
	# vacuum. The faction's share stays non-zero for hits, breaches and strike-craft puffs (heavy_hit_breach_plume,
	# plasma hit gas, the squadron corkscrew); only full non-squadron warship deaths route through this zero gate.
	if is_instance_valid(src) and not ("squadron" in src and src.squadron) and str(_faction_style(src).get("style", "")) == "arc":
		return 0.0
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
	if kind == "vent":   # the weapon shader draws its cards 1.45 times the size it is told, and this picture never was
		m.set_shader_parameter("flame", 1.0)
		m.set_shader_parameter("size_divisor", 1.45)
	m.set_shader_parameter("atlas_rect", Vector4(0.0, 0.0, 1.0, 1.0) if m.has_meta("route") else atlas_crop(kind))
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


# Issue 4256 (Astra review): the loose plate's tumble rate by size class (0 shard, 1 plate, 2 slab). The shard keeps the
# old snap; the bigger, heavier plates (mass 0.3, 0.7, 1.1) turn slower so they read as weight, not confetti.
const PLATE_SPIN := [1.0, 0.6, 0.35]


static func plate_spin(sc: int) -> float:
	return float(PLATE_SPIN[clampi(sc, 0, PLATE_SPIN.size() - 1)])


static func _debris_shadow_mode(sc: int) -> GeometryInstance3D.ShadowCastingSetting:
	return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if sc == 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON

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
			mi.cast_shadow = _debris_shadow_mode(sc)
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
			LEASH._cache_leash_geometry(b)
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
		# Issue 4256 (Astra review): a big plate tumbles slower than a small shard (same three draws, so the seed holds)
		b.angular_velocity = Vector3(fx.rng.randf_range(-6, 6), fx.rng.randf_range(-6, 6), fx.rng.randf_range(-6, 6)) * spd * plate_spin(sc)
		b.linear_damp = damp
		b.angular_damp = damp * 0.5
		# A reused plate takes this throw's leash and rim, even after the live hull is gone.
		b.set_meta("debris_piece", piece)
		b.remove_meta("leash_born")
		var anchor = st.get("anchors", {}).get(piece.get("leash", ""))
		if anchor != null: LEASH._born(b, anchor)
		b.sleeping = false
		b.visible = true
		awake[b] = fx.now
		# The ring can reuse a plate that is still out without parking it first.
		var mesh := b.get_node("mesh") as MeshInstance3D
		mesh.transparency = 0.0
		mesh.cast_shadow = _debris_shadow_mode(sc)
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
	if ResourceLoader.has_cached("res://fx/fx_atlas_stock.gd"): load("res://fx/fx_atlas_stock.gd").prune_fx_evicted(fx)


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
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
	if not LEASH._moving_plate(b) or not fx.dstate.has("debris_awake"): return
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
	if fx.get("perf6") != false:
		# Issue 4326: the same tests in the same order, each plate's birth taken from the list and not looked up by the plate
		var now: float = fx.now
		var born := awake.values()
		var k := -1
		for b in awake.keys():
			k += 1
			if not is_instance_valid(b):
				done.append(b)
				continue
			var plate := b as RigidBody3D
			if plate.freeze or not plate.visible:
				done.append(b)
				continue
			var lived := now - float(born[k])
			if lived < DEBRIS_FREE_S: continue
			if plate.linear_damp < DEBRIS_SETTLE_DAMP:
				plate.linear_damp = DEBRIS_SETTLE_DAMP
				plate.angular_damp = DEBRIS_SETTLE_ADAMP
			if lived >= DEBRIS_REST_S:
				plate.linear_velocity = Vector3.ZERO
				plate.angular_velocity = Vector3.ZERO
				plate.sleeping = true
				done.append(b)
			elif plate.sleeping:
				done.append(b)
		for b in done: awake.erase(b)
		return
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
		if not LEASH._moving_plate(b): continue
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


const REACH_GATE := 1.0 - 1e-6   # four single-precision roundings are at most 2.4e-7 of the squared distance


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
		if not is_same(abort, null) and abort.cancelled(): return -1.0
		for v in verts:
			lo = lo.min(v)
			hi = hi.max(v)
	var mid := (lo + hi) * 0.5
	# Issue 4920: the middle is only known once every vertex has been read, so the farthest one needs a second look. The
	# engine moves each list to the middle and flattens it onto the board in one call. That is single precision, a few
	# parts in ten million off, so it only picks who is measured: REACH_GATE keeps every vertex that could be the farthest,
	# and those are measured in full precision. The reach is the old one to the bit and never short of a vertex.
	var flat := Transform3D(Basis.from_scale(Vector3(1, 0, 1)), Vector3(-mid.x, 0.0, -mid.z))
	var far := 0.0
	var gate := -1.0
	for verts: PackedVector3Array in lists:
		if not is_same(abort, null) and abort.cancelled(): return -1.0
		var off := flat * verts
		for i in off.size():
			if off[i].length_squared() > gate:
				var v := verts[i]
				far = maxf(far, (v.x - mid.x) * (v.x - mid.x) + (v.z - mid.z) * (v.z - mid.z))
				gate = far * REACH_GATE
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
	# Issue 4920: three directions at a time. Turned by a basis whose rows are the directions, a point's x, y and z are its
	# three dot products, and one max keeps all three records. The first point to reach a record wins, as before.
	var keep := {}
	for k in range(0, _dirs.size(), 3):
		var rows := Basis(_dirs[k], _dirs[mini(k + 1, _dirs.size() - 1)], _dirs[mini(k + 2, _dirs.size() - 1)])
		var dots := Transform3D(rows.transposed(), Vector3.ZERO) * pts
		var best := -Vector3.INF
		var at := Vector3i.ZERO
		for i in dots.size():
			var top := best.max(dots[i])
			if top != best:
				if top.x > best.x: at.x = i
				if top.y > best.y: at.y = i
				if top.z > best.z: at.z = i
				best = top
		keep[at.x] = true
		keep[at.y] = true
		keep[at.z] = true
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

# ---------------------------------------------------------------- issue 4249: fracture plan math facades
# The plan's point functions live in fx_death_plan_math.gd; these keep DEATH._break_f and the rest for checks.
static func _waves(r: RandomNumberGenerator, L: float, amp: float, count: int, lam_frac := 0.16) -> Array:
	return PLAN._waves(r, L, amp, count, lam_frac)


static func _wave_sum(waves: Array, q: Vector3) -> float:
	return PLAN._wave_sum(waves, q)


static func _break_f(b: Dictionary, q: Vector3) -> float:
	return PLAN._break_f(b, q)


static func _path_f(b: Dictionary, q: Vector3) -> float:
	return PLAN._path_f(b, q)


static func _break_x(b: Dictionary, z: float) -> float:
	return PLAN._break_x(b, z)


static func _machine_at(plan: Dictionary, q: Vector3) -> int:
	return PLAN._machine_at(plan, q)


static func _piece_at(plan: Dictionary, q: Vector3) -> int:
	return PLAN._piece_at(plan, q)


static func _plan_main(plan: Dictionary, q: Vector3) -> int:
	return PLAN._plan_main(plan, q)


static func _plan_assign(plan: Dictionary, q: Vector3) -> int:
	return PLAN._plan_assign(plan, q)


static func _uf_find(root: PackedInt32Array, i: int) -> int:
	return PLAN._uf_find(root, i)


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
	# Issue 461 (carried from 484): a lance kill tears on the beam's own line (deaths_and_hits.md, "What killed it"). The
	# beam's point and direction (hull space) are set by _lance_recut on the death frame, or by prestart_lethal_cut as the
	# killing shot leaves; the break nearest the beam lies on it, square-ish to the beam. Issue 4382 (Playtest 8 notes 018
	# and 037): it was razor flat, with a small bite and no fragments, so a lance kill read as sliced. It keeps the beam's
	# line, with torn teeth, a small kink, the full bite and real thrown fragments.
	var lance = s.get_meta("lance_line", [])
	var lance_on: bool = lance is Array and lance.size() >= 2
	var primary_b := 0
	var breakup_ok := false
	# only a big metal hull breaks up (audit: a small hull's pop and a Chorus rupture keep one crack), a lance kill too
	var big_metal: bool = story and s.death_big and s.faction != "chorus"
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
	var last := _killing_hit(fx, s)
	if last.size() >= 3 and fx.now - float(last[2]) < 6.0:
		var lz: float = ((last[0] as Vector3) - h.c).z
		if absf(lz) > W * 0.05: zs = signf(lz)
	var lance_b := -1
	if lance_on:
		var lx: float = ((lance[0] as Vector3).x - x0) / L
		if breakup_ok:
			lance_b = primary_b   # the bite, the core and the beam's tear share one joint, measured on the struck side
		elif not transverse.is_empty():
			# issue 1385 (Neon, PR 1383 F5): an authored hull breaks only on its joints (RULEBOOK 5.17: a machine never
			# crosses a seam), so the beam picks the joint nearest it and the tear follows the seam's own plane and path.
			# The pieces keep the joints' sizes.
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
			k = clampf(k * 0.35, -0.22, 0.22)   # issue 4382: torn along the beam, straighter than a blast's break
			amp = L * 0.020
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
		var added: bool = not transverse.is_empty() and bool(transverse[i].get("synthetic", false)) \
			and (i == lance_b or not h.machines.is_empty())
		if added:
			# An added joint (_breakup_joints) has no seam of its own to follow. A lance's takes the beam's line, kink and teeth
			# from above. Any other is a plain plane turned a little. Each keeps off the machines (_clear_tear). A hull with no
			# machine keeps its plain plane as it is, below.
			if i != lance_b:
				n = transverse[i]["n"]
				k *= 0.25
				amp = L * 0.012
			var tear := _clear_tear(h, transverse[i]["at"], L, atan2(n.z, n.x), k, zk, amp)
			yaw = tear[0]
			k = tear[1]
			amp = tear[2]
			n = Vector3(cos(yaw), 0.0, sin(yaw))
			side = Vector3(-n.z, 0.0, n.x)
		# the V kink moves the break's mean line along the hull by k times the mean distance from its crease; move the
		# break back by that much so the pieces keep their planned sizes
		var mean_off := k * (W * 0.25 + zk * zk / W) / maxf(n.x, 0.2)
		breaks.append({"at": Vector3(x0 + u * L - mean_off, h.c.y, h.c.z), "n": n, "side": side,
			"zk": zk, "k": k, "waves": PLAN._waves(r, L, amp, 3)})
		if not transverse.is_empty():
			# Authored joints are weaknesses, with an irregular tear close to the authored plane.
			breaks[-1]["at"] = transverse[i]["at"]
			if not added:
				breaks[-1]["n"] = transverse[i]["n"]
				breaks[-1]["k"] = k * 0.25
				amp = L * (0.016 if i == lance_b else 0.012)
			breaks[-1]["waves"] = PLAN._waves(r, L, amp, 3)   # a second draw for every joint: the bite and the chips draw next
			if s.faction == "chorus" and i != lance_b:
				# Issue 3019: a Chorus split tears through grown tissue, not along a machined seam plane: deeper waves
				# break the flat-plane look of the split edges. Run 7: the waves are twice as long, so the tear is as
				# deep but no steeper than a plain joint's (each octave's slope is amp * TAU / wavelength). The run 1
				# fine fourth octave was four times as steep: a liner a few hundredths of the length inside the
				# plating landed on the other side of the tear (death seam check: B21_11 1, B20_11 6, B22_11 18).
				breaks[-1]["waves"] = PLAN._waves(r, L, L * 0.022, 3, 0.32)
			breaks[-1]["cy"] = h.c.y
			breaks[-1]["cz"] = h.c.z
			breaks[-1]["hw"] = W * 0.5
			var collar := PackedFloat64Array()   # the tear out of a straight collar: its turn, kink and teeth
			var collar_at := Vector3.ZERO
			if small_bay and _straight_seam(transverse[i], L):
				# Issue 4103, widened by 4122 to every metal, glass and obsidian escort: a small open-bay hull whose
				# crosswise seam sits in a straight modular collar (Meridian's H7_23 and H8_23 wander 0.009 to 0.016 L)
				# would open along a clean line. Break out of the collar with a bounded diagonal yaw, V-kink, and
				# 3-octave jagged waves while keeping every piece intact. Issue 4382: on a lance kill too, and beside a machine
				# it first moves aside along the hull, to stay as torn and as turned as it can (RULEBOOK 5.17).
				var s_yaw: float = clampf(yaw * 0.72, -deg_to_rad(24.0), deg_to_rad(24.0))
				var s_k: float = clampf(k * 0.55, -0.45, 0.45)
				var s_amp: float = L * 0.032
				var s_reach: float = absf(tan(s_yaw)) * W * 0.5 + absf(s_k) * W * 0.5 + s_amp * 1.85
				var s_fit: float = minf(1.0, room / maxf(s_reach, 0.0001))
				s_yaw = atan(tan(s_yaw) * s_fit)
				s_k *= s_fit
				s_amp *= maxf(s_fit, 0.65)
				collar_at = Vector3((transverse[i]["at"] as Vector3).x, h.c.y, h.c.z)
				var sn := Vector3(cos(s_yaw), 0.0, sin(s_yaw)).normalized()
				var s_off: float = clampf(s_k * (W * 0.25 + zk * zk / W) / maxf(sn.x, 0.2), -room * 0.25, room * 0.25)
				var aside := _clear_shift(_machine_corners(h, collar_at, L), s_yaw, s_k, zk, s_amp * WAVE_PEAK)
				var move: float = clampf(-s_off, aside.x, aside.y) if aside.x <= aside.y else (aside.x + aside.y) * 0.5
				collar_at.x += clampf(move, -room * 0.25, room * 0.25)
				collar = _clear_tear(h, collar_at, L, s_yaw, s_k, zk, s_amp)
			if not collar.is_empty() and collar[2] > 0.0:
				var sn := Vector3(cos(collar[0]), 0.0, sin(collar[0])).normalized()
				breaks[-1]["at"] = collar_at
				breaks[-1]["n"] = sn
				breaks[-1]["side"] = Vector3(-sn.z, 0.0, sn.x).normalized()
				breaks[-1]["zk"] = zk
				breaks[-1]["k"] = collar[1]
				breaks[-1]["waves"] = PLAN._waves(r, L, collar[2], 3, 0.22)
				if s.death_tier == "destroyer":
					breaks[-1]["skew_end_cap"] = true
					breaks[-1]["seam_x"] = (transverse[i]["at"] as Vector3).x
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
				breaks[-1]["at"] = Vector3(PLAN._break_x(breaks[-1], h.c.z), h.c.y, h.c.z)
			if not added and (lance_on or not collar.is_empty()):   # a lance can open two authored joints
				_trim_teeth(h, breaks[-1], L)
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
			"waves": PLAN._waves(r, L, L * 0.008, 3), "parent": parent, "piece": piece})
	# 3. the bite: on the core's break (a capital: the break beside its biggest piece), on the side that was hit
	var bi := 0
	if breakup_ok:
		bi = mini(primary_b, breaks.size() - 1)   # issue 1236 round 4: the core goes off on the first crack
	elif breaks.size() > 1 and authored.is_empty():
		bi = 0 if float(sizes[0]) + float(sizes[1]) >= float(sizes[1]) + float(sizes[2]) else 1
	elif story and not authored.is_empty():
		bi = mini(primary_b, breaks.size() - 1)   # issue 1236 round 4: the core goes off on the first crack
	var rx: float = L * (0.09 if capital else (0.105 if small_bay else 0.12))
	# centred a little into the bigger of the two pieces, so the bite eats mostly into it and the small one stays small
	var bat: Vector3 = (breaks[bi]["at"] as Vector3) + Vector3.RIGHT * rx * 0.5 * (-1.0 if float(sizes[bi]) > float(sizes[bi + 1]) else 1.0)
	bat.x += PLAN._break_x(breaks[bi], h.c.z + zs * W * 0.4) - float((breaks[bi]["at"] as Vector3).x)   # on the path's hit side
	var out_dir := Vector3(0.0, 0.58, zs * 0.81).normalized() if small_bay else Vector3(0.0, 0.3, zs).normalized()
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
	var ry: float = maxf(W * 0.34, H * 0.48) if small_bay else maxf(W, H) * (0.48 if capital else 0.55)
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
	var bite := {"c": bc, "rx": rx, "ry": ry, "waves": PLAN._waves(r, L, 0.22, 2), "subs": subs, "first": n_main,
		"out": out_dir}
	if not authored.is_empty():
		bite["drill"] = minf(ry * 0.72, H * 0.62) if small_bay else ry * 0.8
	# 4. chips along each break
	var per := 0 if glass_shards else (4 if shatter else 2)
	var chip_seeds := PackedVector3Array()
	for b in breaks:
		for j in per:
			var cs: Vector3 = (b["at"] as Vector3) + (b["side"] as Vector3) * W * r.randf_range(-0.5, 0.5) * (-zs if j == 0 else zs) + Vector3.UP * H * r.randf_range(-0.4, 0.4)
			if b.has("path"): cs.x = PLAN._break_x(b, cs.z)
			chip_seeds.append(cs)
	var chips := {"seeds": chip_seeds, "per": per, "band": L * 0.03, "reach": minf(maxf(W, H) * 0.25, L * 0.05), "first": n_main + nsub}
	if glass_shards: chips = {}
	# 5. scorch on the plating round the wound: the bite and both sides of each break, fading over about a hull width
	var scorch: Array = [Vector4(bc.x, bc.y, bc.z, rx + minf(W, L * 0.12) * 0.6)]
	for b in breaks:
		for side in [-1.0, 1.0]:
			var p: Vector3 = (b["at"] as Vector3) + (b["side"] as Vector3) * W * 0.3 * side + Vector3.UP * H * 0.2
			if b.has("path"): p.x = PLAN._break_x(b, p.z)
			scorch.append(Vector4(p.x, p.y, p.z, minf(W, L * 0.12) * 0.5))
	var n_frag: int = nsub + chip_seeds.size()
	if (not s.death_big and not small_bay) or s.faction == "chorus":
		# issue 1385 (Neon, PR 1383 F2, F3): only a big metal hull, or a small open-bay one (issue 4122), throws the bite
		# and the chips (_make_frags and _throw_frags at its flash), whatever killed it (issue 4382: a lance too). Any other
		# authored small hull (its pop) or an authored Chorus hull (its rupture) never throws them, so carving them left a
		# hole in the wreck: their hull stays on the main pieces instead.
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
			var bb: AABB = (m["box"] as AABB).grow(L * MACHINE_SKIN)
			boxes.append(bb)
			mpiece.append(PLAN._plan_main(plan, bb.get_center()))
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
	return absf(PLAN._break_x(b, p.z) - p.x)


# What a tear with no authored line has to clear: the two near corners of every machine's box, seen from above, as [how far
# off along the hull (below 0: the box reaches past the joint), how far across it, the side of the joint it is on (1 or -1)].
# The first two are turned so the far side reads as the near one. The boxes are the plan's own (fracture_plan step 6). A tear
# that clears the near corners clears the box: the plane falls away behind them faster than the teeth and any kink (at most
# 0.45, on a plane turned 24 degrees) can follow.
static func _machine_corners(h, at: Vector3, L: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for m in h.machines:
		var bb: AABB = (m["box"] as AABB).grow(L * MACHINE_SKIN)
		var way := 1.0 if bb.get_center().x > at.x else -1.0
		var gap: float = bb.position.x - at.x if way > 0.0 else at.x - bb.end.x
		for z: float in [bb.position.z, bb.end.z]:
			out.append(Vector3(gap, (z - at.z) * way, way))
	return out


# A tear at `at` fitted between the machines with every tooth at its longest (RULEBOOK 5.17), as [turn, kink, teeth]. The
# teeth have first call on the room there is, then the turn, then the kink. No teeth: a box reaches the joint itself.
static func _clear_tear(h, at: Vector3, L: float, yaw: float, k: float, zk: float, amp: float) -> PackedFloat64Array:
	var corners := _machine_corners(h, at, L)
	for c in corners: amp = clampf(c.x / WAVE_PEAK, 0.0, amp)
	var turn := _clear_turn(corners, signf(yaw), amp * WAVE_PEAK)
	yaw = clampf(yaw, -turn, turn)
	var bend := _clear_bend(corners, yaw, zk, amp * WAVE_PEAK, signf(k))
	return PackedFloat64Array([yaw, clampf(k, -bend, bend), amp])


# The most a joint can turn, in radians toward `toward` (1 or -1), and keep every corner `teeth` off its plane. A corner is
# gap * cos(turn) + across * sin(turn) from the plane, which is its own distance times the cosine of an angle.
static func _clear_turn(corners: PackedVector3Array, toward: float, teeth: float) -> float:
	var most := PI * 0.5
	for c in corners:
		var gap := maxf(c.x, 0.0)
		var off := maxf(Vector2(gap, c.y).length(), 0.0001)
		most = minf(most, atan2(c.y * toward, gap) + acos(clampf(teeth / off, 0.0, 1.0)))
	return maxf(most, 0.0)


# The most a joint turned `yaw` can kink `toward` a side (1 or -1) round its crease `zk` and still clear them. The kink takes
# the tear to that side only, so the machines on the other side do not count.
static func _clear_bend(corners: PackedVector3Array, yaw: float, zk: float, teeth: float, toward: float) -> float:
	var most := INF
	for c in corners:
		if c.z != toward: continue
		var room := maxf(c.x * cos(yaw) + c.y * sin(yaw) - teeth, 0.0)
		var arm := absf((c.y * cos(yaw) - c.x * sin(yaw)) * c.z - zk)
		most = minf(most, room / maxf(arm, 0.0001))
	return most


# How far along the hull a tear can move and clear every corner with its turn, kink and teeth as they are: [least, most],
# the wrong way round where the machines on its two sides leave it no such place.
static func _clear_shift(corners: PackedVector3Array, yaw: float, k: float, zk: float, teeth: float) -> Vector2:
	var span := Vector2(-INF, INF)
	for c in corners:
		var short: float = teeth - c.x * cos(yaw) - c.y * sin(yaw)
		if c.z == signf(k):
			short += absf(k * ((c.y * cos(yaw) - c.x * sin(yaw)) * c.z - zk))
		# Moving off a corner swings the kink a little toward it, so count that against the move both ways.
		short /= cos(yaw) - signf(short) * absf(k * sin(yaw))
		if c.z > 0.0:
			span.y = minf(span.y, -short)
		else:
			span.x = maxf(span.x, short)
	return span


# A tear on an authored joint keeps the joint's own line, so beside a machine its teeth give way. A joint with no path has a
# kink as well (a path is its own). The kink gets the room the teeth leave, as in _clear_tear.
static func _trim_teeth(h, b: Dictionary, L: float) -> void:
	var line := b.merged({"waves": [], "k": 0.0}, true)
	var room := INF
	var bent := PackedVector2Array()   # the corners the kink takes the tear toward: [their room, how far from its crease]
	for m in h.machines:
		var bb: AABB = (m["box"] as AABB).grow(L * MACHINE_SKIN)
		var way := signf(PLAN._break_f(line, bb.get_center()))
		# The line comes nearest a box at one of the box's corners or beside one of its own.
		var spots := PackedVector3Array()
		for i in 8: spots.append(bb.get_endpoint(i))
		for q: Vector2 in b.get("path", PackedVector2Array()): spots.append(Vector3(q.x, h.c.y, q.y).clamp(bb.position, bb.end))
		for q in spots:
			var gap := way * PLAN._break_f(line, q)
			room = minf(room, gap)
			if way == signf(b["k"]): bent.append(Vector2(gap, absf((q - b["at"]).dot(b["side"]) - float(b["zk"]))))
	var teeth := float(b["waves"][0][2]) * WAVE_PEAK
	var fits := clampf(room / maxf(teeth, 0.0001), 0.0, 1.0)
	for w: Array in b["waves"]: w[2] = float(w[2]) * fits
	var bend := INF
	for c in bent: bend = minf(bend, maxf(c.x - teeth * fits, 0.0) / maxf(c.y, 0.0001))
	b["k"] = clampf(b["k"], -bend, bend)


# Issue 461 (carried from 484: "the cut is prepared before the killing weapon is known"). A lance kill re-cuts the hull on
# the death frame along the beam's line (fracture_plan reads "lance_line"), unless the killing shot already started that
# cut (prestart_lethal_cut). The cut runs on a worker during the tell (1.38 s on a cruiser, 2.0 s on a capital, 0.92 s or
# 1.12 s on a small open-bay escort). A late lance cut can fall back to the previous cut at the split if both have the same
# damage, or to any built older cut once the death's planned end passes (cut_stale_fallback, issue 4382). Only big hulls
# and small open-bay escorts killed by a lance pay for the recut.
static func _lance_recut(fx, s) -> void:
	if not is_instance_valid(s.root):
		return
	# Taken before either slot is replaced: a refresh still uploading must not push out the finished cut behind it.
	var spare := _spare_cut(s)
	if s.has_meta("cut_task"):
		# a damage refresh of the cut is still running (bench round 1: a damaged ship nearly always has one): leave it to
		# finish on its own and start the lance cut beside it. The split checks the damage revision of any fallback.
		var tid: int = s.get_meta("cut_task")
		# Issue 4326: only a look. The refresh is given up here, so it takes no helper lane from the lance cut below.
		if not finish_precompute(fx, s, false):
			drop_cut_meshes(fx, s)
			s.remove_meta("cut_job")  # the detached worker still owns this result
			s.remove_meta("cut_work")
			fx.drop_death_cut(tid)
			s.remove_meta("cut_task")
	_remember_lance(fx, s)
	var small_open_bay := _small_open_bay(s)
	if small_open_bay:
		# Issue 4103: an arrival or damage-refresh cut on a small open-bay escort carries a dorsal blast bite
		# and thrown fragments. Do not keep it as cut_prev, so a lance kill waits for its own recut, torn along the beam,
		# instead of falling back to a wreck bitten by a blast.
		s.remove_meta("cut_prev")
	if s.has_meta("cut_job"):
		var old: Dictionary = s.get_meta("cut_job")
		if old.get("out") != null and not small_open_bay:
			s.set_meta("cut_prev", old)
		s.remove_meta("cut_job")
	_set_aside(s, spare)
	var t0 := Time.get_ticks_usec()
	precompute(fx, s, "cut")
	fx.notes.append("lance recut %s" % str(s.id))
	fx.pend("lance_recut", t0)


# Issue 4382 (Playtest 8 notes 009 and 018): the battle knows a volley kills before its shots land. Start or hurry the
# death's cut as the killing shot leaves, so its flight pays for the cut and the hull breaks on time. The ship still lives
# until fx.death: LETHAL_PRECUT_S after the shot, a ship that survived gives everything back (_update_lethal).
# dir_local is the shot's direction and contact its hit point, both in the hull's own space. A lance with no contact yet is
# marked and no more: a cut along a guessed line would be thrown away when the hit lands (battle.gd _standalone_hit_impact).
const LETHAL_PRECUT_S := 4.0


static func prestart_lethal_cut(fx, s, cause: String, contact: Variant, dir_local: Vector3) -> void:
	if s.dead or s.gone or s.squadron or not is_instance_valid(s.root) or cause in ["dark", "hulk"]:
		return
	s.set_meta("lethal_precut", cause)
	s.set_meta("lethal_precut_at", fx.now)
	fx.dstate.get_or_add("lethal_precuts", {})[s.id] = true
	if fx.get("perf5") != false:
		s.skip_damage_meshes()
	var lance: bool = cause == "cut" and s.faction != "chorus" and not _uses_label_split(s) and (s.death_big or _small_open_bay(s))
	var known: bool = contact is Vector3 and (contact as Vector3).is_finite()
	if lance and known:
		var dir := dir_local if dir_local.is_finite() and not dir_local.is_zero_approx() else Vector3(0.0, 0.0, -float(s.hull.stb_z))
		s.set_meta("lance_line", [contact, dir.normalized(), true])
		s.set_meta("lethal_lance_prestarted", true)
	else:
		s.remove_meta("lance_line")
		s.remove_meta("lethal_lance_prestarted")
	var spare := _spare_cut(s)
	_take_own_cut(fx, s)
	var own := _finished_cut(s, false)
	if not own.is_empty():
		s.set_meta("cut_if_spared", own)   # for a ship that lives, and a big hull's last resort (_spare_cut)
	if lance and not known:
		return
	if s.damage_pending():
		# No cut can read the hull until its rebuild lands. The cut made after it is urgent (precompute reads lethal_precut),
		# and pushes the one before it into cut_prev, so the finished cut that may be there is set aside now.
		if _other_beam(s, s.get_meta("cut_job", {})):
			fx.discard_ship_cut(s)
		_set_aside(s, spare)
		if not s.has_meta("cut_job"):
			precompute(fx, s, cause)
		return
	var job: Dictionary = s.get_meta("cut_job", {})
	var fits: bool = not job.is_empty() and _cut_fits_kill(s, job)
	if fits and (s.has_meta("cut_task") or s.cut_matches_damage(job)):
		if not job.get("built", false):
			_set_aside(s, spare)   # hurrying it can bring a due refresh, which pushes it over cut_prev the same way
			_hurry_cut(fx, s, job)
		return
	# Keep the newest finished cut as the last resort, then cut again for this kill.
	if s.has_meta("cut_job") or s.has_meta("cut_task") or s.has_meta("cut_prev"):
		fx.discard_ship_cut(s)
	_set_aside(s, spare)
	precompute(fx, s, cause)


# The last resort of a death whose newer cut comes too late (_break_up_when_ready).
static func _set_aside(s, spare: Dictionary) -> void:
	if not spare.is_empty():
		s.set_meta("cut_stale_fallback", spare)


# The newest cut of this ship that is built and could break it now. A small open-bay escort keeps none (issue 4103).
static func _spare_cut(s) -> Dictionary:
	return {} if _small_open_bay(s) else _finished_cut(s, true)


# Whether a cut was made for the kill at hand: along the same beam (lance_line), or along none when no lance kills. Each job
# keeps the beam it was torn along.
static func _cut_fits_kill(s, job: Dictionary) -> bool:
	var beam: Array = s.get_meta("lance_line", [])
	var torn: Array = job.get("lance_line", [])
	if beam.is_empty() or torn.is_empty():
		return beam.is_empty() and torn.is_empty()
	return (torn[0] as Vector3).is_equal_approx(beam[0]) and (torn[1] as Vector3).is_equal_approx(beam[1]) and torn.slice(2) == beam.slice(2)


# A cut torn along a beam that is not the one that kills. No death may break on it, not even as a last resort.
static func _other_beam(s, job: Dictionary) -> bool:
	return bool(job.get("lance_cut", false)) and not _cut_fits_kill(s, job)


# A lance was foreseen, and something else kills the ship after all. Its own finished cut comes back if it still matches the
# hull, so it breaks as if no lance had been foreseen.
static func _take_own_cut(fx, s) -> void:
	if s.has_meta("lance_line") or not _other_beam(s, s.get_meta("cut_job", {})):
		return
	var own := _finished_cut(s, false)
	if s.cut_matches_damage(own):
		fx.discard_ship_cut(s)
		s.set_meta("cut_job", own)


# The newest built cut of this ship, whatever its class: one no lance tore, or with lance_too also one torn along the
# beam that kills. The one kept from before the kill was foreseen comes last: another beam's cut may have taken its place.
static func _finished_cut(s, lance_too: bool) -> Dictionary:
	for key in ["cut_job", "cut_prev", "cut_stale_fallback", "cut_if_spared"]:
		var cand: Dictionary = s.get_meta(key, {})
		if _usable_cut_fallback(cand) and not (_other_beam(s, cand) if lance_too else bool(cand.get("lance_cut", false))):
			return cand
	return {}


# An arrival or refresh cut is already on a worker, or uploading, when its ship is about to die or has just died.
# Issue 5387 (Order 5D): immediately promote any queued CutTurn onto a helper lane and enable dynamic worker helpers
# via cut.hurry() so an in-flight refresh/opening cut on a dying capital (e.g. C19_51) never stays single-threaded.
static func _hurry_cut(fx, s, job: Dictionary) -> void:
	var was_priority := bool(job.get("death_priority", false))
	job["death_priority"] = true
	if s.has_meta("cut_work"):
		var cut: CutWork = s.get_meta("cut_work")
		if cut != null:
			cut.skip_lods()
			cut.hurry()
		if s.has_meta("cut_task") and fx.get("perf6") == true:
			var tid: int = int(s.get_meta("cut_task"))
			var fast: int = fx.hurry_death_cut(tid)
			if fast != tid:
				if cut != null:
					cut.task = fast
				s.set_meta("cut_task", fast)
		if not was_priority:
			_poll_dying_cut(fx, s, job)
	elif not was_priority:
		fx.prioritize_death_pieces(s, job)


# Issue 4382: whether a kill camera held on this ship would see it break. False only for a big metal or glass hull with no
# finished cut to fall back on, and either a hull rebuild still running (no cut can start) or no cut started at all.
static func kill_cut_ready(_fx, s) -> bool:
	if not s.death_big or s.squadron or s.faction == "chorus" or not rupture_palette(s).is_empty():
		return true
	if not _spare_cut(s).is_empty():
		return true
	if s.damage_pending():
		return false
	# A label hull's quick split is only ever made at its death, so having none yet says nothing.
	return _uses_label_split(s) or s.has_meta("cut_task") or s.has_meta("cut_job")


static func _forget_lethal(s) -> void:
	for key in ["lethal_precut", "lethal_precut_at", "lethal_lance_prestarted", "cut_if_spared"]:
		s.remove_meta(key)


# A ship still alive LETHAL_PRECUT_S after its killing shot goes back to an ordinary live hull, with its ordinary cut.
static func _update_lethal(fx) -> void:
	var marked: Dictionary = fx.dstate["lethal_precuts"]
	for id in marked.keys():
		var s = fx.ships.get(id)
		if s == null or s.dead or s.gone or not s.has_meta("lethal_precut_at"):
			marked.erase(id)
			if s != null: _forget_lethal(s)
		elif fx.now - float(s.get_meta("lethal_precut_at", -INF)) >= LETHAL_PRECUT_S:
			marked.erase(id)
			_expire_lethal(fx, s)
	if marked.is_empty():
		fx.dstate.erase("lethal_precuts")


# It keeps its newest finished cut that no beam tore. Everything unfinished goes, worker and uploads alike: the shot made
# them urgent, a worker cannot be made ordinary again, and a ship that really is dying must not wait behind them.
static func _expire_lethal(fx, s) -> void:
	var keep := _finished_cut(s, false)
	_forget_lethal(s)
	s.remove_meta("lance_line")
	fx.discard_ship_cut(s)
	if keep.is_empty():
		precompute(fx, s)
		return
	keep.erase("death_priority")
	s.set_meta("cut_job", keep)
	if int(keep.get("damage_revision", 0)) != s.damage_revision:
		s._cut_stale = true
		s._cut_refresh(fx)


# Issue 4382: whether the lance's line is the killing beam's own, not a stand-in for a hit nobody recorded.
static func _lance_known(s) -> bool:
	var line = s.get_meta("lance_line", [])
	return line is Array and line.size() >= 2 and (line.size() < 3 or bool(line[2]))


# What killed the ship, as last_hit holds it: point, direction and time, in hull space. A known lance comes first. Its cut
# can start before the shot lands, when last_hit is an older shot's, and a section blowing out later writes its own.
static func _killing_hit(fx, s) -> Array:
	if _lance_known(s):
		var line: Array = s.get_meta("lance_line", [])
		return [line[0], line[1], fx.now]
	var last = s.get_meta("last_hit", [])
	return last if last is Array else []


# The line a lance kill is cut along. One the killing shot already gave stays through every recut (issue 4382).
static func _remember_lance(fx, s) -> void:
	if _lance_known(s):
		return
	var h = s.hull
	# with no recent hit on record, a per-ship point a little off the middle (an even split reads as sliced, Ryan, Nov 11)
	var lp: Vector3 = h.c + Vector3(h.L * (0.12 if hash(str(s.id)) % 2 == 0 else -0.12), 0.0, 0.0)
	var ld: Vector3 = Vector3(0.0, 0.0, -float(h.stb_z))
	var last = s.get_meta("last_hit", [])
	var known: bool = last is Array and last.size() >= 3 and fx.now - float(last[2]) < 2.0
	if known:
		lp = last[0]
		ld = last[1]
	s.set_meta("lance_line", [lp, ld, known])   # the beam's point, its direction, and whether a real hit gave them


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
		"warp": PLAN._waves(r, s.hull.L, s.hull.L * 0.05, 3) if s.faction == "chorus" else []}


static func _freeze_label_frames(s, inv: Transform3D) -> void:
	var src = s.hull.destruct_node   # issue 4502: untyped, or a freed node fails the assign before the guard
	if not is_instance_valid(src) or not src.is_inside_tree(): return
	var frames := {src: inv * src.global_transform}
	for mi in s.hull.destruct_faces.values():
		if is_instance_valid(mi) and mi.is_inside_tree():
			frames[mi] = inv * mi.global_transform
	s.set_meta("death_label_frames", frames)


# Issue 4103: Meridian open-bay hulls (wreck_skin_ratio > 0) with purely transverse seams (no longitudinal span
# peel, e.g. H7_23 and H8_23) route through _cut so they receive 3-octave jagged waves, forged open-bay lips,
# thick petals, interior polish and buried end-cap breaches instead of straight label splits.
# Issue 4382 (Playtest 8 note 037): the Sunward open-bay capitals V17_37 and V18_51 take the full cut as well, so they get
# cuts made ahead of the death, torn lips, bites, fragments and three-piece breaks. They part on their crosswise seams;
# with the strained death on, a lengthwise deck seam stays held (fracture_plan).
# Non-open-bay v2 fixtures (wreck_skin_ratio == 0, e.g. destruct_v2_fixture.glb.gz) stay on the label-split route.
static func _uses_label_split(s) -> bool:
	if is_same(s, null) or is_same(s.hull, null) or s.hull.destruct_v2.is_empty():
		return false
	if s.faction == "sunward" and s.hull.wreck_skin_ratio > 0.0:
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
# lengthwise seams unless the faction's profile builds them (Sunward's deck peels). Issue 4382: a lance kill breaks the same
# way, on the joint nearest its beam.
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
	var src = h.destruct_node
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
	if s.death_big and s.faction != "chorus":   # issue 4382: a lance kill can part a big hull in three as well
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
		var strip = s.hull.destruct_faces.get(face["node"])
		if not is_instance_valid(strip): return null   # issue 4502: checked before the cast, which reads a freed node in the release build
		var mi := strip as MeshInstance3D
		if mi == null or not frames.has(mi) or not mi.mesh is ArrayMesh or mi.mesh.get_surface_count() != 1 or mi.visible:
			return null
		var arrays: Array = s.arrays_of(mi.mesh, 0)   # issue 4313: read under the load cover (fx.gd _prepare_battle_hulls)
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
const SESSION_CUT_LIMIT := 48
const SESSION_CUT_BYTES := 1536 * 1024 * 1024   # 1536 MiB session store cap (issue 5341)
const SUNWARD_TORN_IRON_SURFACE := "res://fx/atlases/death/sunward_torn_iron_surface.png"
const SUNWARD_TORN_IRON_NORMAL := "res://fx/atlases/death/sunward_torn_iron_normal.png"
static var _sunward_plate_albedo: Texture2D = null
static var _sunward_plate_normal: Texture2D = null
static var _session_cuts: Dictionary = {}   # bucket [faction, L, seeds] -> Array of entries (see _remember_session_cut)
static var _session_cut_count := 0
static var _session_cut_bytes := 0   # not GPU: running byte estimate of _session_cuts entries
static var session_cut_byte_limit := SESSION_CUT_BYTES   # not GPU: test-only override; reset in clear_static()
static var _session_cut_at_last := 0   # not GPU: monotonic tick for session store LRU order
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
	_session_cut_bytes = 0
	session_cut_byte_limit = SESSION_CUT_BYTES
	_session_cut_at_last = 0
	_power_codes = [{}, {}]
	live_fight = false
	live_breaches = 0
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
	d.erase("stand")   # issue 4952: where the surface's stand-in is kept, which never changes the cut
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


static func _session_cut_stamp() -> int:
	var now: int = Time.get_ticks_usec()
	if now <= _session_cut_at_last:
		now = _session_cut_at_last + 1
	_session_cut_at_last = now
	return now


# Issue 4943 (PT10 G7-2): estimate serialized bytes of a session cut entry in O(arrays) without calling var_to_bytes().
static func _stored_bytes(v: Variant, depth: int = 0) -> int:
	if depth > 64:
		return 0
	match typeof(v):
		TYPE_DICTIONARY:
			var d: Dictionary = v
			var total := 64
			for k: Variant in d:
				total += _stored_bytes(k, depth + 1) + _stored_bytes(d[k], depth + 1)
			return total
		TYPE_ARRAY:
			var a: Array = v
			var total := 64
			for item: Variant in a:
				total += _stored_bytes(item, depth + 1)
			return total
		TYPE_PACKED_VECTOR3_ARRAY:
			return (v as PackedVector3Array).size() * 12 + 8
		TYPE_PACKED_COLOR_ARRAY:
			return (v as PackedColorArray).size() * 16 + 8
		TYPE_PACKED_VECTOR4_ARRAY:
			return (v as PackedVector4Array).size() * 16 + 8
		TYPE_PACKED_VECTOR2_ARRAY:
			return (v as PackedVector2Array).size() * 8 + 8
		TYPE_PACKED_FLOAT32_ARRAY:
			return (v as PackedFloat32Array).size() * 4 + 8
		TYPE_PACKED_INT32_ARRAY:
			return (v as PackedInt32Array).size() * 4 + 8
		TYPE_PACKED_FLOAT64_ARRAY:
			return (v as PackedFloat64Array).size() * 8 + 8
		TYPE_PACKED_INT64_ARRAY:
			return (v as PackedInt64Array).size() * 8 + 8
		TYPE_PACKED_BYTE_ARRAY:
			return (v as PackedByteArray).size() + 12
		TYPE_PACKED_STRING_ARRAY:
			var ps: PackedStringArray = v
			var total := 8
			for s: String in ps:
				total += s.length() * 2 + 12
			return total
		TYPE_STRING:
			return (v as String).length() * 2 + 12
		TYPE_STRING_NAME:
			return String(v as StringName).length() * 2 + 12
		TYPE_TRANSFORM3D:
			return 52
		TYPE_BASIS:
			return 40
		TYPE_AABB, TYPE_TRANSFORM2D:
			return 28
		TYPE_PROJECTION:
			return 68
		TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_COLOR, TYPE_PLANE, TYPE_QUATERNION, TYPE_RECT2, TYPE_RECT2I:
			return 20
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return 16
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return 12
	return 16


# A finished cover cut joins the session's store (once per inputs).
static func _remember_session_cut(cut: CutWork) -> void:
	if session_cut_off or not cut.cover_cut or cut.pieces.is_empty() or cut.build_live_meshes:
		return
	var inputs := cut.inputs
	var bucket_key := [inputs["faction"], inputs["L"], inputs["seeds"]]
	var key := _cut_key(inputs)
	var existing: Variant = _session_cuts.get(bucket_key)
	if existing is Array:
		var prev_bucket: Array = existing
		for e: Dictionary in prev_bucket:
			if e["key"] == key:
				e["at"] = _session_cut_stamp()
				return
	var pieces: Variant = _swap_piece_mats(cut.pieces, _cut_mats(inputs), true)
	if is_same(pieces, null):
		return   # a piece drew a material its inputs never named: never keep what cannot be mapped back
	var entry := {"key": key, "pieces": pieces, "lods": cut.lods, "route": cut.split_route,
		"proxy_surfaces_cut": cut.proxy_surfaces_cut,
		"plan": inputs["plan"], "seeds": inputs["seeds"], "cut_usec": cut.cut_usec, "hulls_usec": cut.hulls_usec,
		"at": _session_cut_stamp(), "bytes": 0}
	var need: int = _stored_bytes(entry)
	entry["bytes"] = need
	while _session_cut_count > 0 and (_session_cut_count >= SESSION_CUT_LIMIT or _session_cut_bytes + need > session_cut_byte_limit):
		_drop_oldest_session_cut()
	var bucket: Array = _session_cuts.get_or_add(bucket_key, [])
	bucket.append(entry)
	_session_cut_count += 1
	_session_cut_bytes += need


static func _drop_oldest_session_cut() -> void:
	var at_bucket: Variant = null
	var at_i := -1
	var oldest := 0
	for bk: Variant in _session_cuts:
		var b: Array = _session_cuts[bk]
		for i in b.size():
			var e: Dictionary = b[i]
			var at_t: int = int(e["at"])
			if at_i < 0 or at_t < oldest:
				oldest = at_t
				at_bucket = bk
				at_i = i
	if at_i < 0:
		_session_cut_count = 0
		_session_cut_bytes = 0
		return
	var b: Array = _session_cuts[at_bucket]
	var dropped_bytes: int = int((b[at_i] as Dictionary).get("bytes", 0))
	b.remove_at(at_i)
	if b.is_empty():
		_session_cuts.erase(at_bucket)
	_session_cut_count = maxi(0, _session_cut_count - 1)
	_session_cut_bytes = 0 if _session_cut_count == 0 else maxi(0, _session_cut_bytes - dropped_bytes)
static func prune_session_cuts(keep_factions: Array, max_bytes := -1, max_count := -1) -> int:
	var keep := {}; var dropped := 0
	for raw_f in keep_factions:
		var s := str(raw_f).strip_edges()
		if not s.is_empty(): keep[FactionIds.canon(s)] = true
	for bk: Variant in _session_cuts.keys():
		var fac := FactionIds.canon(str((bk as Array)[0])) if bk is Array and not (bk as Array).is_empty() else ""
		if keep.has(fac): continue
		var b: Array = _session_cuts[bk]; var bucket_bytes := 0
		for e: Dictionary in b: bucket_bytes += int(e.get("bytes", 0))
		_session_cuts.erase(bk); dropped += b.size(); _session_cut_count = maxi(0, _session_cut_count - b.size())
		_session_cut_bytes = 0 if _session_cut_count == 0 else maxi(0, _session_cut_bytes - bucket_bytes)
	while _session_cut_count > 0 and ((max_count > 0 and _session_cut_count > max_count) or (max_bytes > 0 and _session_cut_bytes > max_bytes)):
		var before := _session_cut_count; _drop_oldest_session_cut()
		if _session_cut_count >= before: break
		dropped += before - _session_cut_count
	return dropped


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
		e["at"] = _session_cut_stamp()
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
static func _disk_key(work: CutWork, abort: CutAbort = null) -> String:
	if not _disk_wanted(work):
		return ""
	var hashed := disk_inputs(_cut_key(work.inputs), abort)
	return "" if hashed.is_empty() else CUT_CACHE.key_for(hashed)


static func _disk_wanted(work: CutWork) -> bool:
	return not session_cut_off and work.cover_cut and work.disk_ok and not work.build_live_meshes and work.lods_skipped() \
		and CUT_CACHE.enabled()


# What the disk key hashes besides the cache's version, the engine and the cut code: the session store's key (the inputs
# with poses snapped to KEY_SNAP, so a millionth of board noise is still the same cut), the breakup table's revision
# (issue 4135: a hull cut under an older profile is never served) and whether the dense hulls' proxy cut is on
# (fx_destruct_proxy.gd, VS_DESTRUCT_PROXY): the same hull splits another way with it off, so an entry cut with the proxy
# never serves a launch without it, or the reverse (Arm B on issue 3990). Read on the cut worker, as the cut's own
# PROXY.wants is.
# Issue 4968: each surface goes in as its own hash, so a battle left part way hashes no further one. {} then, and for a
# surface that is not plain data: no key.
static func disk_inputs(cut_key: Dictionary, abort: CutAbort = null) -> Dictionary:
	var cut := cut_key.duplicate()
	var prints := PackedStringArray()
	var surfs: Array = cut_key.get("surfs", [])
	for sd: Dictionary in surfs:
		var stopped: bool = not is_same(abort, null) and abort.cancelled()
		var surf_print := "" if stopped else CUT_CACHE.key_for(sd)
		if surf_print.is_empty():
			return {}
		prints.append(surf_print)
	cut["surfs"] = prints
	return {"cut": cut, "proxy": PROXY.enabled(), "breakup": BREAKUP.REVISION}


# Issue 4968 (PT10 G6-5): one cut's disk look-up, and the batch it is the only item of when it runs beside the cut.
class DiskLook extends RefCounted:
	var key := ""
	var stored := {}
	var batch := CutBatch.new()


# The key, then the stored pieces with this battle's materials, as the session store gives them. A miss or a bad entry
# leaves stored empty. Only the key's time is written on the work: the cut may be running on it.
static func _look_on_disk(work: CutWork, abort: CutAbort, look: DiskLook) -> void:
	var start := Time.get_ticks_usec()
	look.key = _disk_key(work, abort)
	work.note_ms("key_ms", start)
	if look.key.is_empty() or abort.cancelled():   # a battle left while the key was made reads nothing
		return
	var stored := CUT_CACHE.read(look.key)
	if not stored.is_empty():
		var mats := _cut_mats(work.inputs)
		stored["pieces"] = _swap_piece_mats(stored["pieces"], mats, false) if int(stored["mat_count"]) == mats.size() else null
		if is_same(stored["pieces"], null):
			CUT_CACHE.note("rejects")
			stored = {}
	if stored.is_empty():
		CUT_CACHE.note("cold")
	look.stored = stored


# Runs once: on the helper lane, or on the cut's own worker after the cut if the pool never began it. It hands its lane
# back itself, so the cut's batches can have it. A hit stops this cut alone, never the battle's others.
static func _look_beside(_item: int, work: CutWork, abort: CutAbort, look: DiskLook) -> void:
	if not abort.cancelled():
		_look_on_disk(work, abort, look)
		if not look.stored.is_empty():
			work.own_abort.cancel()
	free_cut_lane()


# One cut lane for the look-up, or false: then it comes first. A live fight must have a CPU slot to spare too, or the
# helper could not begin and a stored cut would only turn up after a whole new one.
static func _take_look_lane(share_lanes: bool) -> bool:
	if cut_serial or WorkerThreadPool.get_caller_task_id() < 0 or OS.get_environment("VS_DESTRUCT_LANES") == "0":
		return false
	var cpu := UPLOAD_GATE.cpu_stats()   # slots held, urgent waits, peak
	var crowded: bool = UPLOAD_GATE.live() and (cpu.x >= UPLOAD_GATE.held_limit() or cpu.y > 0)
	return not crowded and _reserve_cut_lanes(1, share_lanes) > 0


# A hit publishes the stored pieces and reports true. Nothing else may still run on the work.
static func _take_disk_cut(work: CutWork, abort: CutAbort, stored: Dictionary) -> bool:
	if stored.is_empty():
		return false
	work.forget_cut_times()
	work.split_route = stored["route"]
	work.proxy_surfaces_cut = int(stored["proxy_surfaces_cut"])
	work.cut_usec = int(stored["cut_usec"])
	work.hulls_usec = int(stored["hulls_usec"])
	work.disk_hit = true
	if abort.publish_base(work, stored["pieces"], [] as Array[ArrayMesh]):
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
	for sd: Dictionary in job.get("surfs", []):
		sd.erase("stand")   # issue 4952: a kept cut holds no hull mesh between battles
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
	if under_cover and s.faction == "glasswrights" and _glass_shard_death(s):
		_prepare_glass_break(fx, s)
	var urgent: bool = s.dead or s.has_meta("lethal_precut")   # issue 4382: a killing shot is already in the air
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
	var worn := {}   # issue 4952: the pose the first wound reads each mesh in
	for row: Dictionary in (s._orig if s.damage_revision == 0 else []):
		worn[row["mid"]] = row["xf"]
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
		var wound_xf: Transform3D = worn.get(mi.get_instance_id(), xf)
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
			# Issue 4952: a pristine outer surface shares the wounds' stand-in (_cut_surface); a wounded hull's cut keeps its own.
			if s.damage_revision == 0 and not sd["interior"] and mi.mesh is ArrayMesh and not BREACH.is_moving_damage_mesh(s, mi):
				sd["stand"] = {"mesh": mi.mesh, "si": si, "xf": wound_xf}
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
		# Issue 4313: a dying hull never waits for LODs (finish_precompute takes the base at its first look), so making them
		# only cost a worker, and a frame long enough for them to finish uploaded every piece a second time.
		if not s.dead or fx.get("perf5") != false:
			cut.skip_lods()
		if urgent:
			cut.hurry()
		# A speculative live refresh need not compete with rendering and physics on their high-priority lanes. This is the
		# geometry's: an opening cut's disk look-up may still take one lane (issue 4968, _take_look_lane).
		cut.use_helpers = urgent or (not refresh and not opening)
		_init_dirs()
		RUPTURE.interior_of(s.faction)
		# Label cuts start at death and can overlap. Leave helpers free for the next dying hull.
		var share_lanes: bool = (under_cover or inputs.has("labels")) and fx.ships.size() > 1
		if not opening:
			if shared_cuts == null and fx.get("perf6") == true:
				fx.next_cut_for = s
			cut.task = fx.submit_death_cut(_run_cut.bind(cut, fx.cut_abort, share_lanes, fx.worker_meshes))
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
	# Issue 4382: every big hull's cause reads "cut", so a lance cut says so itself, and along which beam (_cut_fits_kill).
	job["lance_line"] = s.get_meta("lance_line", [])
	job["lance_cut"] = not (job["lance_line"] as Array).is_empty()
	if urgent:
		job["death_priority"] = true
	# Freeze pose and paint now. An earlier lethal hit can still take the live path.
	if opening:
		fx.queue_opening_cut(s, job, cut)
		return
	s.set_meta("cut_job", job)
	s.set_meta("cut_work", cut)
	s.set_meta("cut_task", cut.task)
	if urgent:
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
		var mesh := _piece_geometry(piece, [], abort, cut)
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
	_take_own_cut(fx, s)
	for key in ["cut_prev", "cut_stale_fallback"]:
		if _other_beam(s, s.get_meta(key, {})):
			s.remove_meta(key)
	var job: Dictionary = s.get_meta("cut_job") if s.has_meta("cut_job") else {}
	if s.cut_matches_damage(job) and not _other_beam(s, job):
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
			# Issue 4217: an in-flight post-damage refresh already matches damage_revision, so keep the newest
			# already-built prior cut as cut_stale_fallback in case the in-flight recut hits the wall cap.
			_set_aside(s, _spare_cut(s))
			_hurry_cut(fx, s, job)
		return
	# Issue 4217: retain an already-built prior cut as a last-resort fallback for when the fresh
	# post-damage recut is not ready by the end of the tell (issue 4382), so breached capitals break
	# into real wreck pieces instead of vanishing into split_route = "none".
	var stale := _spare_cut(s)
	if s.has_meta("cut_job") or s.has_meta("cut_task") or s.has_meta("cut_prev") or s.has_meta("cut_stale_fallback"):
		fx.discard_ship_cut(s)
	_set_aside(s, stale)
	if not s.damage_pending():
		precompute(fx, s, cause)


# A lethal volley can leave several wounds behind the live rebuild. Start the death cut when the last one settles.
static func damage_settled(fx, s) -> void:
	if not s.get_meta("death_hulk", true) and not s.has_meta("death_hidden"):
		_prepare_death_cut(fx, s, str(s.get_meta("death_cause", "blast")))


const CutWork := CUT_TYPES.CutWork   # issue 4249: fx_death_cut_types.gd
const CutAbort := CUT_TYPES.CutAbort


# Issue 4339: the headless renderer keeps its meshes in a list with no lock, so a worker making one beside the main thread
# corrupts it (RID_Owner<DummyMesh>). There the worker cuts and simplifies, and main makes the meshes as it collects the
# cut (_collected_meshes). `worker_meshes` is fx.gd's switch: always true on a screen, set by a check that keeps threads apart.
static func _makes_meshes_here(worker_meshes: bool) -> bool:
	return worker_meshes or DisplayServer.get_name() != "headless" or OS.get_thread_caller_id() == OS.get_main_thread_id()


# The meshes a headless worker left to the main thread, once its base is published. `lods` only after the task is joined.
static func _collected_meshes(pieces: Array, lods: Array) -> Array[ArrayMesh]:
	var out: Array[ArrayMesh] = []
	for i in pieces.size():
		var pc: Dictionary = pieces[i]
		var levels: Array = lods[i] if i < lods.size() else []
		out.append(_piece_geometry(pc, levels))   # the upload gate never holds the main thread
	return out


static func _run_cut(work: CutWork, abort: CutAbort, share_lanes: bool, worker_meshes := false) -> void:
	var job := work.inputs
	var makes_meshes := work.build_live_meshes and _makes_meshes_here(worker_meshes)
	var tc := Time.get_ticks_usec()
	# Issue 3990: a pristine load-cover cut may be on disk from an earlier launch. The key hashes the hull's geometry, so
	# it is made here on the worker, never on the main thread. Issue 4968: with a cut lane free (VS_DESTRUCT_LANES=0: never)
	# a helper makes it while this worker cuts, also for an opening cut, whose geometry keeps to this thread. A hit stops
	# the cut through `stop`. With no lane the look-up comes first.
	var look := DiskLook.new()
	var look_item := _look_beside.bind(work, abort, look)
	var look_task: Array[int] = []
	var stop := abort
	if _disk_wanted(work):
		if not job.has("labels") and _take_look_lane(share_lanes):
			stop = CutAbort.new(abort)
			work.own_abort = stop
			var help := func() -> void: look.batch.help(look_item, 1, true)
			look_task.append(WorkerThreadPool.add_task(help, true, "death cut disk look-up"))
		else:
			_look_on_disk(work, abort, look)
			if _take_disk_cut(work, abort, look.stored):
				return
	work.set_stage("cut")
	if job.has("wreck_skin"):
		var maps: Vector2 = job["cut_texel_maps"]
		var job_surfs: Array = job["surfs"]
		var density := SECTION._hull_texel_density(job_surfs, maps.x, stop)
		job = job.merged({"cut_uv_scale": maxf(SECTION._section_texel_scale(float(job["L"])), 1.02 * density / maxf(maps.y, 1.0))})
	var pieces: Array = []
	if job.has("labels"):
		pieces = _split_labels(job, abort, _helpers_allowed(work), share_lanes, _cut_urgent(work))
		if not pieces.is_empty():
			work.split_route = "labels"
			var labels: Dictionary = job["labels"]
			job = job.merged({"plan": labels["plan"], "seeds": labels["seeds"]}, true)
			if bool(job.get("seam_tell", false)):
				for pc: Dictionary in pieces:
					if abort.cancelled(): return
					CAPS._seal_edges(pc, abort)
				_trace_tell(pieces)
				for pc: Dictionary in pieces: pc.erase("_seal")
	if pieces.is_empty():
		pieces = _cut(job, stop, share_lanes, work)
	var cut_usec := Time.get_ticks_usec() - tc
	if not look_task.is_empty():
		# Run it here only if the pool never began it: the write below needs its key.
		_run_cut_batch(look_item, 1, 0, "death cut disk look-up", look.batch, look_task)
		if _take_disk_cut(work, abort, look.stored):
			return
	if abort.cancelled():
		return
	work.cut_usec = cut_usec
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
			pc["sec_sites"] = SECTION._piece_sites_in(sp, sn, seeds, cen, 5, site_plan, i, off_break)
	var tm := Time.get_ticks_usec()
	var base_meshes: Array[ArrayMesh] = []
	if makes_meshes:
		work.set_stage("piece meshes")
		for pc: Dictionary in pieces:
			var mesh := _piece_geometry(pc, [], abort, work)
			if is_same(mesh, null):
				return
			base_meshes.append(mesh)
	# Capture plain data under sole ownership. Only Pass 4 publishes before packing and writing.
	var disk_key := look.key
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
	if makes_meshes and not work.lods_skipped():
		# Only replace the meshes that have LODs, and never hold up the published base.
		meshes = base_meshes.duplicate()
		for i in lods.size():
			if work.lods_skipped():
				break
			var levels: Array = lods[i]
			if levels.any(func(level: Dictionary) -> bool: return not level.is_empty()):
				var pc_lod: Dictionary = pieces[i]
				var mesh := _piece_geometry(pc_lod, levels, abort, work)
				if is_same(mesh, null):
					return
				meshes[i] = mesh
	abort.publish_lods(work, lods, meshes, Time.get_ticks_usec() - tm)


# When the cut is done, upload the pieces' meshes while the battle is quiet, so the break-up itself only shows them
# (the first break-up cost a 35 ms frame when it built them on the spot).
static func _prebuild(fx, s) -> void:
	if s.dead or bool((s.get_meta("cut_job", {}) as Dictionary).get("death_priority", false)):
		return   # the priority poll takes over from the half-second speculative timer
	if not finish_precompute(fx, s):
		fx.later(fx.now + 0.5, func l_prebuild() -> void: _prebuild(fx, s))
	else:
		s._cut_refresh(fx)


static func _poll_dying_cut(fx, s, job: Dictionary) -> void:
	if s.gone or not is_same(s.get_meta("cut_job", {}), job):
		return
	if finish_precompute(fx, s):
		if not s.dead:
			s._cut_refresh(fx)   # issue 4382: a prestarted cut on a living ship, as _prebuild leaves it
		return
	fx.later(fx.now + 0.000001, _poll_dying_cut.bind(fx, s, job))


# `hurry` moves a dying ship's cut that still waits for a lane (fx.gd hurry_death_cut).
static func finish_precompute(fx, s, hurry := true) -> bool:
	if not s.has_meta("cut_task") or s.has_meta("death_hidden"):
		return true
	var tid: int = s.get_meta("cut_task")
	var job: Dictionary = s.get_meta("cut_job", {})
	var cut: CutWork = s.get_meta("cut_work") if s.has_meta("cut_work") else null
	var worker_done: bool = fx.finish_death_cut(tid)
	if hurry and not worker_done and (s.dead or s.has_meta("lethal_precut")) and cut != null and fx.get("perf6") == true:
		cut.task = fx.hurry_death_cut(tid)
		if cut.task != tid:
			tid = cut.task
			s.set_meta("cut_task", tid)
	if not worker_done:
		# Issue 4313: an opening cut's worker makes this ship's meshes after the base. It stays their one maker: now that they
		# wait for a frame's share, taking the arrays here had main build every piece the worker went on to upload as well.
		if not job.get("death_priority", false) or cut == null or not cut.base_ready() or cut.own_meshes:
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
		for timer: String in CutWork.SUB_TIMERS:
			job[timer] = cut.get(timer)
		if worker_done and not cut.opening_meshes.is_empty():
			job["prepared_meshes"] = cut.opening_meshes
		if worker_done and cut.task >= 0 and not job.get("session_cut", false):
			_remember_session_cut(cut)   # issue 3038: a later battle with this hull and id reuses it
		if cut.build_live_meshes:
			if cut.base_meshes.is_empty():
				cut.base_meshes = _collected_meshes(cut.pieces, cut.lods if worker_done else [])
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


static func _upload_stopped(abort: CutAbort, work: CutWork) -> bool:
	return (not is_same(abort, null) and abort.cancelled()) or (not is_same(work, null) and work.meshes_dropped())


# Issue 4313: the ship gives up a cut its worker is still on. The meshes it has not made are nobody's, so they leave the
# upload gate to the cut that takes its place.
static func drop_cut_meshes(fx, s) -> void:
	if s.has_meta("cut_work") and fx.get("perf5") != false:
		var cut: CutWork = s.get_meta("cut_work")
		if cut != null:
			cut.drop_meshes()


static func _piece_geometry(pc: Dictionary, lods: Array = [], abort: CutAbort = null, work: CutWork = null) -> ArrayMesh:
	var am := ArrayMesh.new()
	var stopped := _upload_stopped.bind(abort, work)
	var dying := Callable() if is_same(work, null) else work.dying
	var surfs: Array = pc["surfs"]
	for si in _piece_surface_count(pc):
		# Issue 4313: a worker waits here for this frame's room, so uploads land a few megabytes a frame, never all in one
		var arrays: Array = (surfs[si] as Dictionary)["arrays"] if si < surfs.size() else pc["cap"]
		if not UPLOAD_GATE.enter(UPLOAD_GATE.bytes_of(arrays), stopped, dying):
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
			if fx != null and fx.death_story and room is ShaderMaterial and pc.get("faction", "") in ROOM_CLOCKS and BREACH.v2_on():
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
		# Issue 4396: this paint is on screen until the live hull's own replaces it (_prepare_wreck_surface), so it reads the
		# grain in the same frame.
		if sd.has("source_pose") and sd["source_pose"] != Transform3D.IDENTITY:
			_piece_part_space(hull_mat, sd["source_pose"])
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


# Every faction's wreck keeps its hull's own paint: the plate tone and grain (issue 4183), and the micro-materials (issue 4396).
const WRECK_PAINT := ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]
# The factions whose wrecked rooms are private copies that restart their settle clock at the split (_restamp_interiors). The
# other three take the shared room of the death moment there, as before: keeping the hull's paint changes no inside.
const ROOM_CLOCKS := ["sunward", "glasswrights", "meridian"]
# The factions whose breakup may wait for that paint, up to WRECK_PAINT_GRACE past the split. The other three split on time:
# they are painted in the tell when there is room, and a piece not painted by then keeps _paint_piece's own copy, which has
# the hull's paint, micro-materials and part space too.
const PAINT_GRACE := ["sunward", "glasswrights", "meridian"]


static func _keep_wreck_paint(faction: String) -> bool:
	return faction in WRECK_PAINT


static func _waits_for_paint(faction: String) -> bool:
	return faction in PAINT_GRACE


# pose: the frame of the part a piece's surface was cut from, in the frame the piece's vertices are in.
static func _piece_part_space(mat: ShaderMaterial, pose: Transform3D) -> void:
	HULL.set_part_space(mat, pose.affine_inverse(), pose.basis.transposed())


# Issue 2966 r8b (Artoo on eea5342f): the painted copy's back-face depth line is Sunward only until a matched Glasswright
# wreck capture shows it; Glasswright keeps the live shader as it is.
static func _wreck_depth_copy(faction: String) -> bool:
	return faction == "sunward"


const WRECK_PAINT_GRACE := 0.25


static func _wreck_paint_deadline(s) -> float:
	return float(s.get_meta("death_split", INF)) + (WRECK_PAINT_GRACE if _waits_for_paint(s.faction) else 0.0)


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
	var part = s.meshes[slot.x]
	if not is_instance_valid(part): return
	var live := part as MeshInstance3D
	if live == null or live.mesh == null or slot.y >= live.mesh.get_surface_count(): return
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
			_piece_part_space(mat, pose)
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
	# Issue 4256: Eclipse keeps the metal cap's torn geometry (and its cached cuts) but not its metal finish
	mat.set_shader_parameter("cap_shade", shade_cap(pc))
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


# Issue 4256 (Playtest 7 roadmap 4255, item 1): an Eclipse hull's torn faces took the metal cap's sheen (metallic 0.56 on
# the lip). Its plating is a shade composite, so its cap material drops the metal finish and keeps its violet heat.
static func shade_cap(pc: Dictionary) -> bool:
	return str(pc.get("faction", "")) == "eclipse" and int(pc.get("cap_kind", CAP_METAL)) == CAP_METAL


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
	var fast := PLAN.perf6
	var pts: PLAN.Points = PLAN.Points.new(plan) if fast else null
	var calm_pts: PLAN.Points = PLAN.Points.new(calm) if fast else null
	var proxy_hits: Array[int] = [0]
	var part_piece := _small_parts(plan, vl, idx, abort, calm, pre, proxy_hits, pts, calm_pts) if interior and whole_faces else PackedInt32Array()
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
				pk0 = DEFER_PIECE if defer_skin else _inside_piece(plan, calm, vl, vp, a0, b0, c0, interior, pts, calm_pts)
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
				var pk := DEFER_PIECE if defer_skin else _inside_piece(plan, calm, vl, vp, a, b, c, interior, pts, calm_pts)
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
						if vp[ia] == -9: vp[ia] = pts.piece_at(qa) if fast else PLAN._piece_at(plan, qa)
						if vp[ib] == -9: vp[ib] = pts.piece_at(qb) if fast else PLAN._piece_at(plan, qb)
						var cut := vp[ia] != vp[ib]
						if not cut and l2 > sample * sample:
							# a long edge can pass a tooth, a chip or the bite with both ends on one piece: look between
							var k := clampi(int(ceil(sqrt(l2) / sample)), 2, 12)
							for j in range(1, k):
								var between := qa.lerp(qb, float(j) / k)
								if (pts.piece_at(between) if fast else PLAN._piece_at(plan, between)) != vp[ia]:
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
				if vp[a] == -9: vp[a] = pts.piece_at(vl[a]) if fast else PLAN._piece_at(plan, vl[a])
				var middle := (vl[a] + vl[b] + vl[c]) / 3.0
				if (pts.piece_at(middle) if fast else PLAN._piece_at(plan, middle)) != vp[a]:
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
				var pk := DEFER_PIECE if defer_skin else _inside_piece(plan, calm, vl, vp, a, b, c, interior, pts, calm_pts)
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
		pre: PackedInt32Array = PackedInt32Array(), proxy_hits: Array[int] = [],
		pts: PLAN.Points = null, calm_pts: PLAN.Points = null) -> PackedInt32Array:
	var L := float(plan["L"])
	var fast := not is_same(pts, null)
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
	if fast:
		for t in range(0, idx.size() - 2, 3):   # PLAN._uf_find written out, for this loop and the three below
			var ra := wid[idx[t]]
			while root[ra] != ra:
				root[ra] = root[root[ra]]
				ra = root[ra]
			for k in range(1, 3):
				var rb := wid[idx[t + k]]
				while root[rb] != rb:
					root[rb] = root[root[rb]]
					rb = root[rb]
				if ra != rb:
					root[rb] = ra
		for w in wpos.size():
			var r := w
			while root[r] != r:
				r = root[r]
			root[w] = r                # every corner now points straight at its root
	else:
		for t in range(0, idx.size() - 2, 3):
			var ra := PLAN._uf_find(root, wid[idx[t]])
			for k: int in [1, 2]:
				var rb := PLAN._uf_find(root, wid[idx[t + k]])
				if ra != rb:
					root[rb] = ra
	var lo := {}
	var hi := {}
	for w in wpos.size():
		var r := root[w] if fast else PLAN._uf_find(root, w)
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
		var r := root[w] if fast else PLAN._uf_find(root, w)
		var ext: Vector3 = (hi[r] as Vector3) - (lo[r] as Vector3)
		if maxf(ext.x, maxf(ext.y, ext.z)) > L * SMALL_PART:
			continue
		var pk := pts.piece_at(wpos[w]) if fast else PLAN._piece_at(plan, wpos[w])
		var got: int = int(decided.get(r, -9))
		if got == -9:
			var middle := ((lo[r] as Vector3) + (hi[r] as Vector3)) * 0.5
			pk = pk if (pts.piece_at(middle) if fast else PLAN._piece_at(plan, middle)) == pk else SMALL_PART_DROP
			decided[r] = pk
		elif got != pk:
			decided[r] = SMALL_PART_DROP
	var out := PackedInt32Array()
	out.resize(idx.size() / 3)
	for t in range(0, idx.size() - 2, 3):
		out[t / 3] = int(decided.get(root[wid[idx[t]]] if fast else PLAN._uf_find(root, wid[idx[t]]), -1))
	_whole_quads(plan, calm, vl, idx, wid, wpos, out, abort, pre, proxy_hits, pts, calm_pts)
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
		pre: PackedInt32Array = PackedInt32Array(), proxy_hits: Array[int] = [],
		pts: PLAN.Points = null, calm_pts: PLAN.Points = null) -> void:
	var fast := not is_same(pts, null)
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
				if wp[w] == -9: wp[w] = pts.piece_at(wpos[w]) if fast else PLAN._piece_at(plan, wpos[w])
				if pk == -9: pk = wp[w]
				elif wp[w] != pk: whole = false
		if not whole:
			var along := false
			if not calm.is_empty():
				for q: int in tri:
					if fast:
						if calm_pts.along(vl[idx[q * 3]], vl[idx[q * 3 + 1]], vl[idx[q * 3 + 2]]): along = true
					elif _along_break(calm, vl[idx[q * 3]], vl[idx[q * 3 + 1]], vl[idx[q * 3 + 2]]): along = true
			if along: continue    # a bulkhead along the break keeps the r8 path below (its whole-to-middle send failed the seam check)
			pk = SMALL_PART_DROP
		for q: int in tri:
			out[q] = pk


# Issue 2966 r8 (Neon look r7: five bands of black triangles across the bow's bulkhead): an inside face that lies along
# the break (a bulkhead or deck the tear runs through edgewise, found on the break's calm surface) crosses the wavy tear
# again and again, and every small triangle on the tear was dropped, so the wall was left in bands of holes. On such a
# face no triangle is dropped: each goes to the piece its middle lies in, so the wall parts in whole torn patches along
# the wave, the same as the plating (death_seam_check: no inside triangle outside its piece). -1: drop.
static func _inside_piece(plan: Dictionary, calm: Dictionary, vl: PackedVector3Array, vp: PackedInt32Array, a: int, b: int, c: int, interior: bool,
		pts: PLAN.Points = null, calm_pts: PLAN.Points = null) -> int:
	if not is_same(pts, null):
		var middle := (vl[a] + vl[b] + vl[c]) / 3.0
		if interior and not calm_pts.along(vl[a], vl[b], vl[c]):
			if vp[a] == -9: vp[a] = pts.piece_at(vl[a])
			if vp[b] == -9: vp[b] = pts.piece_at(vl[b])
			if vp[c] == -9: vp[c] = pts.piece_at(vl[c])
			if vp[a] != vp[b] or vp[b] != vp[c]: return -1
		return pts.piece_at(middle)
	if not calm.is_empty() and _along_break(calm, vl[a], vl[b], vl[c]):
		return PLAN._piece_at(plan, (vl[a] + vl[b] + vl[c]) / 3.0)
	if interior and _torn(plan, vl, vp, a, b, c): return -1
	return PLAN._piece_at(plan, (vl[a] + vl[b] + vl[c]) / 3.0)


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
		var f := absf(PLAN._break_f(b, c))
		if f < near:
			near = f
			best = b
	if best.is_empty(): return false
	var h := L * 0.004
	var g := Vector3(PLAN._break_f(best, c + Vector3(h, 0, 0)) - PLAN._break_f(best, c - Vector3(h, 0, 0)),
		PLAN._break_f(best, c + Vector3(0, h, 0)) - PLAN._break_f(best, c - Vector3(0, h, 0)),
		PLAN._break_f(best, c + Vector3(0, 0, h)) - PLAN._break_f(best, c - Vector3(0, 0, h)))
	if g.length_squared() < 1e-20: return false
	return absf(g.normalized().dot(n)) > 0.87


# An inside triangle still across the tear at the finest split (its corners on different pieces): the strip the tear
# runs through is blown away, so no corner of an inside panel stands past its own piece's torn line.
static func _torn(plan: Dictionary, vl: PackedVector3Array, vp: PackedInt32Array, a: int, b: int, c: int) -> bool:
	for i: int in [a, b, c]:
		if vp[i] == -9: vp[i] = PLAN._piece_at(plan, vl[i])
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
# Issue 4313: while a fight is live (fx.gd _pace_workers) the cuts also leave one logical core in LIVE_SPARE free. Every
# lane busy at once took the main thread's own core away for whole time slices (main-thread spans of 4 ms took 54 ms).
# 0 under the load cover, in captures and headless, where nothing is on screen to stutter.
const LIVE_SPARE := 5
static var live_fight := false
static var live_breaches := 0   # issue 4928 (G4-1): active live breach workers accounted for in small-host sub-helper cap


static func _cut_lane_budget() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	var ratio := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))
	var low := clampi(int(threads * ratio), 1, maxi(threads - 1, 1))
	return maxi(threads - 2 - low - (threads / LIVE_SPARE if live_fight else 0), 0)


# Issue 4326: how many cuts run at once on the low-priority lanes; the next one waits for one of them to end.
static func low_lanes() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	var ratio := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))
	return clampi(int(threads * ratio), 1, maxi(threads - 1, 1))


static func live_worker_budget() -> int: return UPLOAD_GATE.held_limit()
static func lanes_in_use() -> int:
	_lane_budget_lock.lock(); var n := _lanes_in_use; _lane_budget_lock.unlock(); return n
# Issue 4928 (G4-1): cap cut helper lanes during live fights so workers share the <= 50% budget; sub-helpers yield to live breaches.
static func _live_lane_cap(budget: int, sub := false) -> int:
	if not live_fight or budget <= 0: return budget
	var half := live_worker_budget(); var low := low_lanes()
	var cap := maxi(half - low, 1)
	if sub:
		cap = maxi(half - low - live_breaches, 0) if live_breaches > 0 else maxi(cap / 2, 1)
		if live_breaches > 0 and half - low > 1: cap = mini(cap, maxi((half - low) / 2, 1))
	elif low < 2 and live_breaches >= half:
		cap = 0
	return mini(budget, cap)


static func take_cut_lane() -> bool:
	_lane_budget_lock.lock()
	var room := _lanes_in_use < _live_lane_cap(_cut_lane_budget())
	if room:
		_lanes_in_use += 1
	_lane_budget_lock.unlock()
	return room


static func run_on_cut_lane(work: Callable) -> void:
	work.call()
	free_cut_lane()


static func free_cut_lane() -> void:
	_lane_budget_lock.lock()
	_lanes_in_use -= 1
	_lane_budget_lock.unlock()


static func cut_lanes(work: int) -> int:
	return mini(_cut_lane_budget(), work)


static func _helpers_allowed(progress: CutWork) -> bool:
	return is_same(progress, null) or progress.use_helpers or progress.dying()


static func _cut_urgent(progress: CutWork) -> bool:
	return not is_same(progress, null) and progress.dying()


# Issue 5387 (Order 5D): urgent dying cuts may use full non-breach headroom inside the G4-1 <= 50% core cap
# while non-dying background cuts yield sub-helpers whenever any urgent/dying worker waits at UPLOAD_GATE.
static func _urgent_sub_lane_cap(budget: int) -> int:
	if not live_fight or budget <= 0:
		return budget
	var half := live_worker_budget()
	var low := low_lanes()
	var room := maxi(half - low - live_breaches, 1 if half - low > 1 and live_breaches < half - low else 0)
	return mini(budget, room)


static func _reserve_cut_lanes(work: int, share_lanes: bool, urgent := false) -> int:
	if not urgent and live_fight and UPLOAD_GATE.cpu_stats().y > 0:
		return 0
	var total := _urgent_sub_lane_cap(_cut_lane_budget()) if urgent else _live_lane_cap(_cut_lane_budget(), true)
	var limit := mini(work, total) if urgent else mini(work, (total + 1) / 2 if share_lanes else total)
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

	# With no CPU slot free a helper gives up at once. wait (issue 4968): it asks again until the batch is over.
	# urgent (issue 5387): a dying ship's helpers claim urgent CPU slots so they never bail behind background work.
	func help(work: Callable, count: int, wait := false, urgent := false) -> void:
		var slot := UPLOAD_GATE.cpu_slot(urgent, over if wait else Callable(), Callable(), wait)
		if slot < 0: return
		lock.lock()
		if closed:
			lock.unlock()
			if slot > 0: UPLOAD_GATE.release_cpu()
			return
		helpers += 1
		lock.unlock()
		run(work, count, true)
		lock.lock()
		helpers -= 1
		lock.unlock()
		if slot > 0: UPLOAD_GATE.release_cpu()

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

	func over() -> bool:
		lock.lock()
		var done := closed
		lock.unlock()
		return done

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


# Issue 4968: batch and jobs carry on one already begun (a cut's disk look-up).
static func _run_cut_batch(work: Callable, count: int, lanes: int, label: String, batch := CutBatch.new(), jobs: Array[int] = [], urgent := false) -> void:
	# A task join inside Godot's pool can run queued low-priority work on this stack, bypassing its cap.
	# The parent claims work too. Once all items are claimed, wait only for helpers already running.
	# Keep the batch alive in queued callables so late helpers can still see it is closed.
	var help := func() -> void: batch.help(work, count, false, urgent)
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
	var urgent := _cut_urgent(progress)
	var parallel := not cut_serial and worker and _helpers_allowed(progress)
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
		lanes = _reserve_cut_lanes(surfs.size() - 1, share, urgent)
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
			surfs.size(), lanes, "death cut surfaces", CutBatch.new(), [], urgent)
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
	# Re-read dying status after surface cuts so a ship that died mid-refresh gets parallel helpers for seal and polish.
	urgent = _cut_urgent(progress)
	parallel = not cut_serial and worker and _helpers_allowed(progress)
	var has_open_bay_skin: bool = job.has("wreck_skin") or (not pieces.is_empty() and (pieces[0] as Dictionary).has("wreck_skin"))
	var authored := bool(job.get("authored", false))
	var overlap := authored and parallel and not has_open_bay_skin and pieces.size() > 1
	var cut_faction: String = str(job.get("faction", ""))
	var open_bay := has_open_bay_skin and (cut_faction == "sunward" or cut_faction == "meridian") and not plan.is_empty()
	var clock: CutWork = CutWork.new() if is_same(progress, null) else progress   # issue 4968: the sub-timers' only sink
	var envelope_start := Time.get_ticks_usec()
	var envelope: TriangleMesh = SECTION._section_envelope(pieces, abort) if authored and not overlap and not open_bay else null
	var seal_start := Time.get_ticks_usec()
	if not is_same(progress, null):
		progress.envelope_usec = seal_start - envelope_start
	if open_bay:
		# Issue 2966 / 4103 polish: trim protruding thin slivers, cull floating orphan shards, and fracture/bend exposed
		# interior decks and bulkheads inward along the break planes and bite crater rim.
		# Issue 4920: the fit reference and every piece's own bend test start from the same plating triangles, so each piece
		# is read out once, before the polish. The reads are copies, so the reference can then be built beside the polish.
		# The bend tests cannot share it: a piece bends its rooms inside its own plating and the thrown fragments, and the
		# whole hull would call a point enclosed that lies outside its piece, which moves the torn lips (note 037).
		var skins: Array[PackedVector3Array] = []
		skins.resize(pieces.size())
		lanes = _reserve_cut_lanes(pieces.size() - 1, share_lanes, urgent) if parallel and pieces.size() > 1 else 0
		_run_cut_batch(func(i: int) -> void:
			var own := PackedVector3Array()
			var skin_pc: Dictionary = pieces[i]
			TEARS._open_bay_append_skin(skin_pc, own, abort)
			skins[i] = own, pieces.size(), lanes, "death cut open-bay skin", CutBatch.new(), [], urgent)
		var hull_skin := PackedVector3Array()
		var frag_skin := PackedVector3Array()
		var polish_pis := PackedInt32Array()
		for pi: int in pieces.size():
			var pc_item: Dictionary = pieces[pi]
			hull_skin.append_array(skins[pi])
			if bool(pc_item.get("frag", false)):
				frag_skin.append_array(skins[pi])
			else:
				polish_pis.append(pi)
		urgent = _cut_urgent(progress)
		parallel = not cut_serial and worker and _helpers_allowed(progress)
		var polish_lanes := _reserve_cut_lanes(polish_pis.size(), share_lanes, urgent) if parallel and polish_pis.size() > 1 else 0
		var hull_fit: Array[TriangleMesh] = [null]
		_run_cut_batch(func(i: int) -> void:
			if not is_same(abort, null) and abort.cancelled(): return
			if i == 0:
				var fit_start := Time.get_ticks_usec()
				if authored: hull_fit[0] = SECTION._section_trimesh(hull_skin)
				if not is_same(progress, null): progress.envelope_usec = Time.get_ticks_usec() - fit_start
				return
			var polish_pc: Dictionary = pieces[polish_pis[i - 1]]
			var pfaces: PackedVector3Array = skins[polish_pis[i - 1]] + frag_skin
			TEARS._polish_open_bay_piece(polish_pc, plan, SECTION._section_trimesh(pfaces), abort),
			polish_pis.size() + 1, polish_lanes, "death cut open-bay polish", CutBatch.new(), [], urgent)
		envelope = hull_fit[0]
		if not is_same(abort, null) and abort.cancelled(): return []
		if cut_faction == "meridian":
			_breach_internal_end_caps(pieces, plan, envelope, abort, parallel, share_lanes, urgent)
			if not is_same(abort, null) and abort.cancelled(): return []
	# issue 2425: first every piece finds its boundary edges, then a loop is capped only when the cut made it: a cut edge
	# borders two pieces, while a rim the source mesh already had open (a dieted plate's underside, a nozzle mouth) borders
	# one. Only boundary edges are counted, so this costs next to nothing beside the seal itself.
	urgent = _cut_urgent(progress)
	parallel = not cut_serial and worker and _helpers_allowed(progress)
	lanes = _reserve_cut_lanes(pieces.size(), share_lanes, urgent) if parallel and pieces.size() > 1 else 0
	var edges_start := Time.get_ticks_usec()
	if lanes == 0:
		if overlap:
			envelope = SECTION._section_envelope(pieces, abort)
			clock.envelope_usec = Time.get_ticks_usec() - edges_start
			edges_start = Time.get_ticks_usec()
		for pc: Dictionary in pieces:
			if not is_same(abort, null) and abort.cancelled(): return []
			CAPS._seal_edges(pc, abort)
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
				fitted[0] = SECTION._section_envelope(shells, abort)
				if not is_same(progress, null):
					progress.envelope_usec = Time.get_ticks_usec() - start
			else:
				CAPS._seal_edges(pieces[i - 1], abort)
				clock.note_ms("seal_edges_ms", edges_start), pieces.size() + 1, lanes, "death cut edges", CutBatch.new(), [], urgent)
		envelope = fitted[0]
	else:
		_run_cut_batch(func(i: int) -> void:
			var pc_i: Dictionary = pieces[i]
			CAPS._seal_edges(pc_i, abort), pieces.size(), lanes, "death cut edges", CutBatch.new(), [], urgent)
	if lanes == 0 or not overlap:   # beside the envelope each piece has noted its own end, as this one can be the envelope's
		clock.note_ms("seal_edges_ms", edges_start)
	if not is_same(abort, null) and abort.cancelled(): return []
	# The edge batch handed its lanes back, so the loops reserve their own (Artoo on PR 2427).
	urgent = _cut_urgent(progress)
	parallel = not cut_serial and worker and _helpers_allowed(progress)
	lanes = _reserve_cut_lanes(pieces.size(), share_lanes, urgent) if parallel and pieces.size() > 1 else 0
	var sides := {}
	for pc: Dictionary in pieces:
		var seal: Dictionary = pc.get("_seal", {})
		var ends: Dictionary = seal.get("ends", {})
		for key: AABB in ends.values():
			sides[key] = int(sides.get(key, 0)) + 1
	if bool(job.get("seam_tell", false)): _trace_tell(pieces)
	var loops_start := Time.get_ticks_usec()
	if lanes == 0:
		for pc: Dictionary in pieces:
			if not is_same(abort, null) and abort.cancelled(): return []
			CAPS._seal_loops(pc, abort, envelope, sides)
	else:
		_run_cut_batch(func(i: int) -> void:
			var pc_i: Dictionary = pieces[i]
			CAPS._seal_loops(pc_i, abort, envelope, sides), pieces.size(), lanes, "death cut seals", CutBatch.new(), [], urgent)
	clock.seal_usec = Time.get_ticks_usec() - seal_start
	clock.seal_envelope_ms = float(clock.envelope_usec) / 1000.0
	clock.note_ms("seal_loops_ms", loops_start)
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
			pc["cut_uv_scale"] = job.get("cut_uv_scale", SECTION._section_texel_scale(job_L))
		if bool(job.get("small_open_bay", false)):
			pc["small_open_bay"] = true
		pieces.append(pc)
	return pieces


# Reuse the piece packer without its fracture classifier or the procedural seal.
# All reads are from the settled wound snapshot, including new edge indices.
static func _split_labels(job: Dictionary, abort: CutAbort = null, helpers := false, share_lanes := false, urgent := false) -> Array:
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
	var lanes := _reserve_cut_lanes(surfs.size() - 1, share_lanes, urgent) if parallel else 0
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
			surfs.size(), lanes, "death label surfaces", CutBatch.new(), [], urgent)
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
		TEARS._sunward_jagged_label_damage(pieces, plan, float(job.get("L", 1.0)), abort)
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


# Issue 4326: every LinerWound.contains of one triangle's middle and corners in one call, from flat copies.
class LinerWounds:
	var n := 0
	var marks: Array[BREACH.Ent] = []
	var c := PackedVector3Array()
	var nrm := PackedVector3Array()
	var t1 := PackedVector3Array()
	var t2 := PackedVector3Array()
	var inner := PackedFloat64Array()
	var outer := PackedFloat64Array()
	var radius2 := PackedFloat64Array()
	var lip := PackedFloat64Array()

	func _init(liners: Array[LinerWound]) -> void:
		for w: LinerWound in liners:
			n += 1
			marks.append(w.mark)
			c.append(w.mark.c)
			nrm.append(w.mark.n)
			t1.append(w.mark.t1)
			t2.append(w.mark.t2)
			inner.append(w.inner)
			outer.append(w.outer)
			radius2.append(w.radius2)
			lip.append(w.mark.R * 0.08)

	func contains_any(q0: Vector3, q1: Vector3, q2: Vector3, q3: Vector3) -> bool:
		for i in n:
			for j in 4:
				var d := (q0 if j == 0 else q1 if j == 1 else q2 if j == 2 else q3) - c[i]
				if d.length_squared() > radius2[i]: continue
				var h := d.dot(nrm[i])
				if h >= -inner[i] and h <= outer[i] and marks[i].edge(d.dot(t1[i]), d.dot(t2[i])) < lip[i]: return true
		return false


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
	# Issue 4326: one flat copy of the plan and of the wounds per block, so a triangle takes no shared lock to be placed
	var fast := PLAN.perf6
	var pts: PLAN.Points = PLAN.Points.new(plan) if fast else null
	var marks: BREACH.Marks = BREACH.Marks.new(open_wounds) if fast and not open_wounds.is_empty() and not is_sunward_liner else null
	var linings: LinerWounds = LinerWounds.new(liners) if fast and is_sunward_liner else null
	# Issue 4920: with every triangle's piece known and no wound, liner or mirror to test, a stretch of neighbours in one
	# piece goes over in one call, in the same order as one by one.
	if open_wounds.is_empty() and not is_sunward_liner and not flip and whole_piece >= 0:
		buckets[whole_piece].append_array(idx.slice(begin * 3, end * 3))
		return {"buckets": buckets, "hits": 0, "edges": edges}
	if open_wounds.is_empty() and not is_sunward_liner and not flip and not tri_piece.is_empty():
		var run := begin
		var held := -1
		for t in range(begin, end):
			if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return {}
			var to := tri_piece[t]
			if to == DEFER_PIECE and not labelled:
				var middle := (vl[idx[t * 3]] + vl[idx[t * 3 + 1]] + vl[idx[t * 3 + 2]]) / 3.0
				to = pts.piece_at(middle) if fast else PLAN._piece_at(plan, middle)
			if to == held: continue
			if held >= 0: buckets[held].append_array(idx.slice(run * 3, t * 3))
			run = t
			held = to
		if held >= 0: buckets[held].append_array(idx.slice(run * 3, end * 3))
		return {"buckets": buckets, "hits": 0, "edges": edges}
	for t in range(begin * 3, end * 3, 3):
		if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return {}
		var a := idx[t]
		var b := idx[t + 1]
		var cc := idx[t + 2]
		var q := (vl[a] + vl[b] + vl[cc]) / 3.0 if needs_center else Vector3.ZERO
		# A baked strip or inner hull liner must not put a wall across an existing breach.
		if not open_wounds.is_empty():
			if fast:
				if is_sunward_liner:
					if linings.contains_any(q, vl[a], vl[b], vl[cc]): continue
				elif marks.removes_any(q, vl[a], vl[b], vl[cc]): continue
			elif is_sunward_liner:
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
				var middle := (vl[a] + vl[b] + vl[cc]) / 3.0
				best = pts.piece_at(middle) if fast else PLAN._piece_at(plan, middle)
			if best < 0: continue
		elif not plan.is_empty():
			var pk_pre: int = pre[t / 3] if not pre.is_empty() else -1
			if pk_pre >= 0:
				proxy_assigned_tris += 1
			best = pk_pre if pk_pre >= 0 else (pts.piece_at(q) if fast else PLAN._piece_at(plan, q))
		else:
			# issue 484: a Chorus rupture tears along warped lines, not flat Voronoi planes
			var qw: Vector3 = q
			if not warp.is_empty(): qw = q + Vector3(1.0, 0.4, 0.6) * PLAN._wave_sum(warp, q)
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
	# Issue 4952: the surface as PROXY.stocked takes it. Empty: the stand-in is the cut's own.
	var shared: Dictionary = (sd["stand"] as Dictionary).merged({"arrays": arr, "at": xf}) if sd.has("stand") else {}
	var nv: int = v.size()
	if not plan.is_empty():
		if sd.has("anchor"):
			tri_piece.resize(idx.size() / 3)
			var anchor: Vector3 = sd["anchor"]
			tri_piece.fill(PLAN._piece_at(plan, anchor))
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
			var pre_rf: PackedInt32Array = PROXY.plan_pieces(vl, idx, sp, _piece_at, pre_margin, PLAN.Points.new(sp) if PLAN.perf6 else null, shared, helpers)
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
			shared = {}   # split along the tears: no longer the source surface
	var classify_start := Time.get_ticks_usec()
	var liners: Array[LinerWound] = []
	if is_sunward_liner:
		for e: BREACH.Ent in open_wounds:
			if e.has_cut(): liners.append(LinerWound.new(e))
	var pre: PackedInt32Array = PROXY.plan_pieces(vl, idx, plan, _piece_at, 0.0, PLAN.Points.new(plan) if PLAN.perf6 else null, shared, helpers) if not plan.is_empty() and tri_piece.is_empty() and whole_piece < 0 else PackedInt32Array()
	var nt := idx.size() / 3
	var worker_now := WorkerThreadPool.get_caller_task_id() >= 0 or WorkerThreadPool.get_caller_group_id() >= 0
	var urgent_now := _cut_urgent(progress)
	# Match _cut's cold_load4() gate so urgent refresh/opening cuts escalate only when parallel surfaces are allowed.
	var can_escalate := not plan.is_empty() or HULL.cold_load4()
	var helpers_now := helpers or (not cut_serial and worker_now and urgent_now and can_escalate)
	var blocks := ceili(float(nt) / CUT_BLOCK_TRIS) if helpers_now and not labelled and nt >= CUT_BLOCK_TRIS * 2 else 1
	var lanes := _reserve_cut_lanes(blocks - 1, true, urgent_now) if blocks > 1 else 0
	var buckets: Array[PackedInt32Array] = []
	var collect_edge := not labelled and route_plan.is_empty()
	if lanes > 0:
		var results: Array[Dictionary] = []
		results.resize(blocks)
		_run_cut_batch(func(k: int) -> void:
			results[k] = _classify_block(k * CUT_BLOCK_TRIS, mini((k + 1) * CUT_BLOCK_TRIS, nt), idx, vl,
				tri_piece, pre, whole_piece, flip, labelled, open_wounds, is_sunward_liner, liners, route_plan, warp, seeds, pieces, abort),
			blocks, lanes, "death cut triangles", CutBatch.new(), [], urgent_now)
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
	# Issue 4920: every piece of a surface shares its frame, so each source normal and tangent is turned once, here, and the
	# pieces only copy. The engine turns the normals in one call (-ZERO leaves even a -0.0 as it was); a tangent is read as
	# one Vector4 instead of four floats. The sums are the old ones, so the values are the same to the bit.
	var normals := PackedVector3Array()
	var tangents := PackedVector4Array()
	var frame := xf.basis
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv:
		normals = Transform3D(normal_basis, -Vector3.ZERO) * (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array)
		for i in nv:
			normals[i] = normals[i].normalized()
	if not is_same(abort, null) and abort.cancelled(): return
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4:
		tangents = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).to_byte_array().to_vector4_array()
		# a mirror turns the binormal over as well as the winding, on plating and rooms alike (issue 4396)
		var hand := -1.0 if flip else 1.0
		for i in nv:
			var t4 := tangents[i]
			var tv := (frame * Vector3(t4.x, t4.y, t4.z)).normalized()
			tangents[i] = Vector4(tv.x, tv.y, tv.z, t4.w * hand)
	var uv := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == nv: uv = arr[Mesh.ARRAY_TEX_UV]
	var uv2 := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == nv: uv2 = arr[Mesh.ARRAY_TEX_UV2]
	var col := PackedColorArray()
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv: col = arr[Mesh.ARRAY_COLOR]
	var has_n := not normals.is_empty()
	var has_t := not tangents.is_empty()
	var has_uv := not uv.is_empty()
	var has_uv2 := not uv2.is_empty()
	var has_col := not col.is_empty()
	# The pieces share nothing they write, so they can be packed side by side. Only the surfaces the cut waits for borrow
	# lanes: the rooms, whose charts are slow, and the densest one. Two each, so the plating still finds lanes to sort.
	urgent_now = _cut_urgent(progress)
	helpers_now = helpers or (not cut_serial and worker_now and urgent_now and can_escalate)
	var slow: bool = helpers_now and nt >= CUT_BLOCK_TRIS and (section or (job.get("surfs", [sd]) as Array).all(func(other: Dictionary) -> bool:
		return (other["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size() <= v.size()))
	lanes = _reserve_cut_lanes(mini(ns - 1, 2), true, urgent_now) if slow else 0
	_run_cut_batch(func(c: int) -> void:
		var tri: PackedInt32Array = buckets[c]
		if tri.is_empty() or (not is_same(abort, null) and abort.cancelled()): return
		var remap := PackedInt32Array()   # 0 = not met yet, positive = this piece's index + 1
		remap.resize(nv)
		var order := PackedInt32Array()
		var nidx := PackedInt32Array()
		nidx.resize(tri.size())
		for i in tri.size():
			if (i & 8191) == 0 and not is_same(abort, null) and abort.cancelled(): return
			var o := tri[i]
			var m := remap[o]
			if m == 0:
				order.append(o)
				m = order.size()
				remap[o] = m
			nidx[i] = m - 1
		var na: Array = []
		na.resize(Mesh.ARRAY_MAX)
		var n := order.size()
		var pv := PackedVector3Array()
		pv.resize(n)
		var dn := PackedVector3Array()
		dn.resize(n if has_n else 0)
		var dt := PackedVector4Array()
		dt.resize(n if has_t else 0)
		var d1 := PackedVector2Array()
		d1.resize(n if has_uv else 0)
		var d2 := PackedVector2Array()
		d2.resize(n if has_uv2 else 0)
		var dc := PackedColorArray()
		dc.resize(n if has_col else 0)
		for i in n:
			var o := order[i]
			pv[i] = vl[o]
			if has_n: dn[i] = normals[o]
			if has_t: dt[i] = tangents[o]
			if has_uv: d1[i] = uv[o]
			if has_uv2: d2[i] = uv2[o]
			if has_col: dc[i] = col[o]
		na[Mesh.ARRAY_VERTEX] = pv
		if has_n: na[Mesh.ARRAY_NORMAL] = dn
		if has_t: na[Mesh.ARRAY_TANGENT] = dt.to_byte_array().to_float32_array()
		if has_uv: na[Mesh.ARRAY_TEX_UV] = d1
		if has_uv2: na[Mesh.ARRAY_TEX_UV2] = d2
		if has_col: na[Mesh.ARRAY_COLOR] = dc
		na[Mesh.ARRAY_INDEX] = nidx
		var pc: Dictionary = pieces[c]
		var projected := bool(sd.get("room_finish", false)) or sd.has("joint_face")
		var fmt := int(sd.get("fmt", 0))
		if section:
			var cut_chart := job.has("wreck_skin") and sd.has("joint_face")
			var scale := float(job.get("cut_uv_scale", SECTION._section_texel_scale(float(job.get("L", 1.0))))) if cut_chart else SECTION._section_texel_scale(float(job.get("L", 1.0)))
			if SECTION._section_room_charts(na, scale, projected, abort, cut_chart):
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
		pc["n"] = int(pc["n"]) + n
		var step := maxi(1, n / 120)
		var points: PackedVector3Array = pc["pts"]
		for i in range(0, n, step):
			points.append(pv[i])
		pc["pts"] = points, ns, lanes, "death cut pack", CutBatch.new(), [], urgent_now)
	if not is_same(abort, null) and abort.cancelled(): return
	if not is_same(progress, null):
		progress.note_surface_times(classify_start - start, pack_start - classify_start, Time.get_ticks_usec() - pack_start)
		if proxy_assigned_tris > 0:
			progress.note_proxy_surface()


# ---------------------------------------------------------------- issue 4253: open-bay, end-cap and jagged label tear facades
# The open-bay polish, end-cap breach and Sunward label damage live in fx_death_tears.gd; these keep DEATH._open_bay_* and the rest.
static func _open_bay_bite_eval(bite: Dictionary, q: Vector3) -> Vector2:
	return TEARS._open_bay_bite_eval(bite, q)


static func _open_bay_hull_slices(pc: Dictionary, abort: CutAbort) -> Dictionary:
	return TEARS._open_bay_hull_slices(pc, abort)


static func _open_bay_in_slice(slices: Dictionary, p: Vector3, margin: float) -> bool:
	return TEARS._open_bay_in_slice(slices, p, margin)


static func _open_bay_near_hull(pts: PackedVector3Array, p: Vector3, lim2: float) -> bool:
	return TEARS._open_bay_near_hull(pts, p, lim2)


static func _open_bay_append_skin(pc: Dictionary, out: PackedVector3Array, abort: CutAbort) -> void:
	TEARS._open_bay_append_skin(pc, out, abort)


static func _open_bay_point_enclosed(tm: TriangleMesh, p: Vector3, tol: float) -> bool:
	return TEARS._open_bay_point_enclosed(tm, p, tol)


# ---------------------------------------------------------------- issue 4249: Sunward peel facades
# The Sunward peel and carve geometry lives in fx_death_peel.gd; these keep DEATH._sunward_* for checks.
static func _sunward_break_dist(br: Dictionary, p: Vector3) -> float:
	return PEEL._sunward_break_dist(br, p)


static func _sunward_valid_tri(vl: PackedVector3Array, a: int, b: int, c: int) -> bool:
	return PEEL._sunward_valid_tri(vl, a, b, c)


static func _sunward_peel_reach(u: float, side: float) -> float:
	return PEEL._sunward_peel_reach(u, side)


static func _sunward_peel_y_wave(u: float, z_norm: float, side: float, cap_h: float) -> float:
	return PEEL._sunward_peel_y_wave(u, z_norm, side, cap_h)


static func _sunward_peel_field(p: Vector3, peel: Dictionary) -> float:
	return PEEL._sunward_peel_field(p, peel)


static func _sunward_peel_spec(base_pc: Dictionary, cap_pc: Dictionary, br: Dictionary, base_pi: int, cap_pi: int, L: float, abort: CutAbort) -> Dictionary:
	return PEEL._sunward_peel_spec(base_pc, cap_pc, br, base_pi, cap_pi, L, abort)


static func _sunward_peel_transfer_skin(arr: Array, peel: Dictionary, L: float, abort: CutAbort) -> Dictionary:
	return PEEL._sunward_peel_transfer_skin(arr, peel, L, abort)


static func _sunward_compact_raw(arr: Array, keep_idx: PackedInt32Array) -> Array:
	return PEEL._sunward_compact_raw(arr, keep_idx)


static func _sunward_curl_peel_rim(pc: Dictionary, peel: Dictionary, is_cap: bool, L: float, abort: CutAbort) -> void:
	PEEL._sunward_curl_peel_rim(pc, peel, is_cap, L, abort)


static func _sunward_jagged_joint_face(pc: Dictionary, peel: Dictionary, L: float) -> void:
	PEEL._sunward_jagged_joint_face(pc, peel, L)


static func _sunward_peel_blast_sdf(p: Vector3, peel: Dictionary, is_vertical_rib: bool) -> float:
	return PEEL._sunward_peel_blast_sdf(p, peel, is_vertical_rib)


static func _sunward_break_blast_sdf(p: Vector3, plan: Dictionary, L: float, is_vertical_rib: bool, faction: String = "", hbox: AABB = AABB()) -> float:
	return PEEL._sunward_break_blast_sdf(p, plan, L, is_vertical_rib, faction, hbox)


static func _sunward_carve_sdf(p: Vector3, plan: Dictionary, peel_zones: Array, L: float, is_vertical_rib: bool, cut_mode: bool, faction: String = "", hbox: AABB = AABB()) -> float:
	return PEEL._sunward_carve_sdf(p, plan, peel_zones, L, is_vertical_rib, cut_mode, faction, hbox)


static func _sunward_carve_interior_surface(arr: Array, plan: Dictionary, peel_zones: Array, hbox: AABB, L: float, cut_mode: bool, abort: CutAbort, faction: String = "") -> Array:
	return PEEL._sunward_carve_interior_surface(arr, plan, peel_zones, hbox, L, cut_mode, abort, faction)


static func _open_bay_near_any_break(plan: Dictionary, p: Vector3, band: float) -> bool:
	return TEARS._open_bay_near_any_break(plan, p, band)


static func _open_bay_bend_vertex(plan: Dictionary, p: Vector3, hbox: AABB, slices: Dictionary, piece_tm: TriangleMesh, L: float, peel_zones: Array = [], faction: String = "") -> Vector3:
	return TEARS._open_bay_bend_vertex(plan, p, hbox, slices, piece_tm, L, peel_zones, faction)


static func _open_bay_solve_bends(surf_verts: Array, tris_per_surf: Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, abort: CutAbort, peel_zones: Array = [], faction: String = "") -> Dictionary:
	return TEARS._open_bay_solve_bends(surf_verts, tris_per_surf, plan, hbox, slices, envelope, L, abort, peel_zones, faction)


static func _open_bay_compact_surface(arr: Array, keep_tris: PackedInt32Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, do_bend: bool, shift_uv: bool = true, bwid: PackedInt32Array = PackedInt32Array(), bend_orig: PackedVector3Array = PackedVector3Array(), bend_pos: PackedVector3Array = PackedVector3Array()) -> Array:
	return TEARS._open_bay_compact_surface(arr, keep_tris, plan, hbox, slices, envelope, L, do_bend, shift_uv, bwid, bend_orig, bend_pos)


static func _polish_open_bay_piece(pc: Dictionary, plan: Dictionary, piece_tm: TriangleMesh, abort: CutAbort) -> void:
	TEARS._polish_open_bay_piece(pc, plan, piece_tm, abort)


static func _end_cap_break_x(br: Dictionary, z: float, bx: float) -> float:
	return TEARS._end_cap_break_x(br, z, bx)


static func _end_cap_outer_clearance(tm: TriangleMesh, q: Vector3, skin_w: float, max_need: float = INF) -> float:
	return TEARS._end_cap_outer_clearance(tm, q, skin_w, max_need)


static func _end_cap_breach_sdf(p: Vector3, spec: Dictionary) -> float:
	return TEARS._end_cap_breach_sdf(p, spec)


static func _end_cap_carve_surface(arr: Array, specs: Array, L: float, normal_min: float, abort: CutAbort) -> Dictionary:
	return TEARS._end_cap_carve_surface(arr, specs, L, normal_min, abort)


static func _end_cap_has_candidate(pc: Dictionary, br: Dictionary, bx: float, inward_sign: float, y_lo: float, y_hi: float, z_lo: float, z_hi: float, L: float) -> bool:
	return TEARS._end_cap_has_candidate(pc, br, bx, inward_sign, y_lo, y_hi, z_lo, z_hi, L)


static func _end_cap_break_slab_tm(pieces: Array, br: Dictionary, bx: float, L: float, fallback: TriangleMesh, abort: CutAbort) -> TriangleMesh:
	return TEARS._end_cap_break_slab_tm(pieces, br, bx, L, fallback, abort)


static func _breach_piece_end_caps(pc: Dictionary, specs: Array, L: float, abort: CutAbort) -> void:
	TEARS._breach_piece_end_caps(pc, specs, L, abort)


static func _breach_internal_end_caps(pieces: Array, plan: Dictionary, envelope: TriangleMesh, abort: CutAbort, parallel := false, share_lanes := false, urgent := false) -> void:
	if urgent:
		var reserve := func(work: int, share: bool) -> int: return _reserve_cut_lanes(work, share, true)
		var run_batch := func(work: Callable, count: int, lanes: int, label: String) -> void:
			_run_cut_batch(work, count, lanes, label, CutBatch.new(), [], true)
		TEARS._breach_internal_end_caps(pieces, plan, envelope, abort, parallel, share_lanes, reserve, run_batch)
	else:
		TEARS._breach_internal_end_caps(pieces, plan, envelope, abort, parallel, share_lanes, _reserve_cut_lanes, _run_cut_batch)


static func _sunward_jagged_label_damage(pieces: Array, plan: Dictionary, L: float, abort: CutAbort) -> void:
	TEARS._sunward_jagged_label_damage(pieces, plan, L, abort)


# ---------------------------------------------------------------- issue 4253: seal and cap facades
# The seal and cap geometry lives in fx_death_caps.gd; these keep DEATH._seal_*, DEATH._cap_* and the rest for checks.
const LIP_MID := CAPS.LIP_MID


static func _seal_piece(pc: Dictionary, abort: CutAbort = null, envelope: TriangleMesh = null) -> void:
	CAPS._seal_piece(pc, abort, envelope)


static func _seal_edges(pc: Dictionary, abort: CutAbort = null) -> void:
	CAPS._seal_edges(pc, abort)


static func _seal_loops(pc: Dictionary, abort: CutAbort = null, envelope: TriangleMesh = null, sides: Variant = null) -> void:
	CAPS._seal_loops(pc, abort, envelope, sides)


static func _cap_outline(cap: Dictionary, outline: PackedVector3Array, bounds: AABB, quantum: float,
		pc: Dictionary, hull_opening := true, abort: CutAbort = null) -> void:
	CAPS._cap_outline(cap, outline, bounds, quantum, pc, hull_opening, abort)


static func _carries_rooms(pc: Dictionary) -> bool:
	return CAPS._carries_rooms(pc)


static func _forged_lip(cap: Dictionary, outline: PackedVector3Array, centre: Vector3, inward: Vector3, depth: float,
		skin: float) -> void:
	CAPS._forged_lip(cap, outline, centre, inward, depth, skin)


static func _wander(u: float, k: float) -> float:
	return CAPS._wander(u, k)


static func _loop_torn(plan: Dictionary, outline: PackedVector3Array) -> bool:
	return CAPS._loop_torn(plan, outline)


static func _rand01(p: Vector3, k: float) -> float:
	return CAPS._rand01(p, k)


static func _cap_petals(cap: Dictionary, outline: PackedVector3Array, centre: Vector3, inward: Vector3, radius: float, quantum: float, span_len: float, thick := 0.0, small_open_bay := false) -> void:
	CAPS._cap_petals(cap, outline, centre, inward, radius, quantum, span_len, thick, small_open_bay)


static func _thick_petal(cap: Dictionary, a: Vector3, b: Vector3, a2: Vector3, b2: Vector3, out: Vector3, reach: float, mid: Vector3, inward: Vector3, thick: float) -> void:
	CAPS._thick_petal(cap, a, b, a2, b2, out, reach, mid, inward, thick)


# ---------------------------------------------------------------- issue 4249: section kit facades
# The section fit, kit and UV charts live in fx_death_section.gd; these keep DEATH._section_* and the rest for checks.
const SectionFit := SECTION.SectionFit
const FleshCapFit := SECTION.FleshCapFit


static func _section_envelope(pieces: Array, abort: CutAbort) -> TriangleMesh:
	return SECTION._section_envelope(pieces, abort)


static func _section_trim_flesh_face(cap: Dictionary, fit: FleshCapFit, a: Vector3, b: Vector3, c: Vector3,
		ca: Color, cb: Color, cc: Color, depth: int, abort: CutAbort) -> void:
	SECTION._section_trim_flesh_face(cap, fit, a, b, c, ca, cb, cc, depth, abort)


static func _section_trim_flesh(cap: Dictionary, envelope: TriangleMesh, length: float, abort: CutAbort) -> void:
	SECTION._section_trim_flesh(cap, envelope, length, abort)


static func _section_faces(sd: Dictionary, faces: PackedVector3Array, abort: CutAbort) -> void:
	SECTION._section_faces(sd, faces, abort)


static func _section_trimesh(faces: PackedVector3Array) -> TriangleMesh:
	return SECTION._section_trimesh(faces)


static func _section_shell(pc: Dictionary, abort: CutAbort) -> TriangleMesh:
	return SECTION._section_shell(pc, abort)


static func _section_rooms(pc: Dictionary, abort: CutAbort) -> TriangleMesh:
	return SECTION._section_rooms(pc, abort)


static func _section_kit(cap: Dictionary, pc: Dictionary, outline: PackedVector3Array, rim: PackedVector3Array, indices: PackedInt32Array,
		polygon: PackedVector2Array, centre: Vector3, x: Vector3, y: Vector3, inward: Vector3, lip_depth: float,
		bounds: AABB, quantum: float, abort: CutAbort) -> bool:
	return SECTION._section_kit(cap, pc, outline, rim, indices, polygon, centre, x, y, inward, lip_depth, bounds, quantum, abort)


static func _inside_rim(fit: SectionFit, edge: Vector3, candidate: Vector3) -> Vector3:
	return SECTION._inside_rim(fit, edge, candidate)


static func _section_recess(cap: Dictionary, fit: SectionFit, outline: PackedVector3Array, rim: PackedVector3Array,
		polygon: PackedVector2Array, indices: PackedInt32Array, inset: Array[PackedVector2Array], abort: CutAbort,
		strict_rim := false) -> bool:
	return SECTION._section_recess(cap, fit, outline, rim, polygon, indices, inset, abort, strict_rim)


static func _section_clear_backing(fit: SectionFit, back: PackedVector3Array, mouth: PackedVector3Array,
		indices: PackedInt32Array, abort: CutAbort) -> void:
	SECTION._section_clear_backing(fit, back, mouth, indices, abort)


static func _section_inset_point(edge: Vector2, inset: Array[PackedVector2Array]) -> Vector2:
	return SECTION._section_inset_point(edge, inset)


static func _section_modules(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, rect: Rect2,
		narrow: float, glass: bool, faction: String, bend: float) -> void:
	SECTION._section_modules(cap, fit, footprint, rect, narrow, glass, faction, bend)


static func _section_members(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, strip: Rect2,
		front: float, back: float, role: Color, skew := 0.0) -> void:
	SECTION._section_members(cap, fit, footprint, strip, front, back, role, skew)


static func _section_profile(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, profile: PackedVector2Array,
		front: float, back: float, role: Color) -> void:
	SECTION._section_profile(cap, fit, footprint, profile, front, back, role)


static func _section_loft(cap: Dictionary, fit: SectionFit, ring: PackedVector2Array, front: float, back: float, role: Color,
		whole := false) -> bool:
	return SECTION._section_loft(cap, fit, ring, front, back, role, whole)


static func _section_tri(cap: Dictionary, fit: SectionFit, a: Vector3, b: Vector3, c: Vector3,
		role: Color, da: float, db: float, dc: float) -> void:
	SECTION._section_tri(cap, fit, a, b, c, role, da, db, dc)


static func _section_bone(cap: Dictionary, fit: SectionFit, polygon: PackedVector2Array, rect: Rect2, narrow: float) -> void:
	SECTION._section_bone(cap, fit, polygon, rect, narrow)


static func _cap_lit_tri(cap: Dictionary, a: Vector3, b: Vector3, c: Vector3, facing: Vector3,
		ca: Color, cb: Color, cc: Color) -> void:
	SECTION._cap_lit_tri(cap, a, b, c, facing, ca, cb, cc)


static func _cap_tri(cap: Dictionary, a: Vector3, b: Vector3, c: Vector3, color: Color,
		color_b := Color.TRANSPARENT, color_c := Color.TRANSPARENT) -> void:
	SECTION._cap_tri(cap, a, b, c, color, color_b, color_c)


static func _section_texel_scale(length: float) -> float:
	return SECTION._section_texel_scale(length)


static func _section_chart(n: Vector3) -> Vector2i:
	return SECTION._section_chart(n)


static func _section_frame(n: Vector3, u: Vector3, v: Vector3) -> Vector4:
	return SECTION._section_frame(n, u, v)


static func _section_sliver_uvs(va: Vector3, vb: Vector3, vc: Vector3, ref_n: Vector3, scale: float, out_uv: PackedVector2Array) -> Vector3:
	return SECTION._section_sliver_uvs(va, vb, vc, ref_n, scale, out_uv)


static func _section_cap_charts(arr: Array, scale: float, abort: CutAbort, exact := false) -> void:
	SECTION._section_cap_charts(arr, scale, abort, exact)


static func _section_room_charts(arr: Array, scale: float, project: bool, abort: CutAbort, exact := false) -> bool:
	return SECTION._section_room_charts(arr, scale, project, abort, exact)


static func _hull_texel_density(surfs: Array, pixels: float, abort: CutAbort = null) -> float:
	return SECTION._hull_texel_density(surfs, pixels, abort)


static func _cap_bone(cap: Dictionary, a: Vector3, b: Vector3, n: Vector3, wa: float, wb: float) -> void:
	SECTION._cap_bone(cap, a, b, n, wa, wb)


static func _piece_sites_in(sp: PackedVector3Array, sn: PackedVector3Array, seeds: PackedVector3Array, cen: Vector3, count: int, plan := {}, index := -1, off_break := 0.0) -> PackedVector3Array:
	return SECTION._piece_sites_in(sp, sn, seeds, cen, count, plan, index, off_break)


static func _near_break(plan: Dictionary, q: Vector3, reach: float) -> bool:
	return SECTION._near_break(plan, q, reach)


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


# ---------------------------------------------------------------- the death

# fx.death books this under prof "death" (issue 616: it was booked here as well, so the profile showed twice the time).
static func death(fx, s, cause: String, kill: Dictionary = {}) -> float:
	if not s.dead and not s.gone:
		s.set_meta("death_kill", kill)
	return _death_inner(fx, s, cause)


static func _death_inner(fx, s, cause: String) -> float:
	if s.dead or s.gone: return 0.0
	s.dead = true
	if cause != "cut" and s.has_meta("lethal_lance_prestarted"):
		s.remove_meta("lance_line")   # the kill was not the lance the shot foresaw
	if fx.get("perf5") != false:
		s.skip_damage_meshes()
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
	s.remove_meta("death_break_rate")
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
		# Issue 1238 (F5.1): a Chorus cruiser, capital or Bio-Titan swells and bleeds spores for its class's length before
		# the skin gives, so it no longer pops like a drone; its timeline also gives it the kill slow-motion beat (fx.death).
		var otl := DeathTimeline.new(s.death_big, 1, s.death_tier, "rupture", true)
		s.set_meta("death_timeline", otl)
		s.set_meta("death_split", T + otl.cut)
		fx.later(T + otl.cut, func l_break_up() -> void: _break_up_when_ready(fx, s, "rupture", s.fac.damage_glow, T + otl.cut + 2.5))
		BEATS.cause_cues(fx, s, cause, T, otl.cut)   # issue 1586: a ram or the star's pull still shows on the rupture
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
		if _uses_label_split(s):
			_remember_lance(fx, s)
		elif not _lance_prestarted(s):
			_lance_recut(fx, s)
	_prepare_death_cut(fx, s, cause)
	_forget_lethal(s)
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
		if not s.death_big and not melt and not s.has_meta("glass_tell_origin"):
			for i in timeline.chain.size():
				fx.later(T + float(timeline.chain[i]), _small_chain.bind(fx, s, lp, ln, i))
	fx.later(T + timeline.cut, func l_break_up() -> void: _break_up_when_ready(fx, s, cause, tint, T + timeline.end))
	BEATS.on_death(fx, s, cause, T, timeline.cut)
	return timeline.end


# Issue 4382: the killing lance already has its own cut, of the hull as it is now. One made before the shot's own wounds
# is cut again along the same beam, and kept as the last resort (_lance_recut).
static func _lance_prestarted(s) -> bool:
	if not s.has_meta("lethal_lance_prestarted") or not s.has_meta("cut_job"):
		return false
	var job: Dictionary = s.get_meta("cut_job", {})
	return _lance_known(s) and bool(job.get("lance_cut", false)) and _cut_fits_kill(s, job) and s.cut_matches_damage(job)


# Issue 463: all small-death starts are real surface points, including a wing formation's gaps.
static func _small_hit(fx, s) -> Dictionary:
	var last := _killing_hit(fx, s)
	if last.size() >= 3 and fx.now - float(last[2]) < 2.0:
		var dir: Vector3 = (last[1] as Vector3).normalized()
		var hit: Dictionary = s.hull.ray((last[0] as Vector3) - dir * s.hull.L, dir)
		if not hit.is_empty(): return hit
	return s.hull.surface_sample(-1, 2.0, "death")


# Issue 4540: the deep blast and a capital core's mix dip on a station's first site, a lighter blast on each of the rest.
# They wait on the effect clock with the pictures, so a pause holds them and a teardown drops them.
static func _station_boom(fx, p: Vector3, faction: String, first: bool) -> void:
	var sx = fx.sound()
	if sx == null: return
	sx.play("boom_l" if first else "boom_m", {"pos": p, "death": true, "variant": faction})
	if first and sx.has_method("mix_duck"):
		sx.mix_duck(DEATH_AUDIO.CORE_DUCK_DB, DEATH_AUDIO.CORE_DUCK_S)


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
		fx.later(at, _station_boom.bind(fx, p, faction, j == 0))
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
# Each puff lives half a second (rule 6.4 caps flame at 0.70 s), and the trail runs until just before the break, however
# long the tell is (issue 4382). A longer tell spreads the same few puffs, so a rolling hull never grows a smoke body.
# No trail pulse bypasses the flash counter.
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
	var split_span := float(s.get_meta("death_split", 0.0)) - float(s.get_meta("death_start", 0.0))
	var trail_end := maxf(split_span - 0.04, 0.70)
	if fx.quality == "low" or age >= trail_end or age < float(s.get_meta("death_trail_next", 0.10)) or melting(s): return
	if s.faction == "glasswrights": return
	s.set_meta("death_trail_next", age + trail_end / 7.0)
	var site: Array = s.get_meta("death_tear", [])
	if site.size() != 2: return
	var pose := _death_pose(s, motion)
	var p: Vector3 = pose * (site[0] as Vector3)
	var n: Vector3 = (pose.basis * (site[1] as Vector3)).normalized()
	var vel: Vector3 = held_velocity(fx, s) + n * s.hull.L * 0.35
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
	var source: String = mat.shader.code
	var known: Dictionary = _power_codes[1 if strain else 0]
	var row: Array = known.get(source, [])
	if row.is_empty():
		var code := power_code(source, strain)
		row = [code, "death power down " + str(code.hash())]
		known[source] = row
	mat.shader = HULL.shared_shader(row[0], row[1])
	return mat


# Issue 4313: the power-down shader's text depends only on the damage shader's text and the strain flag. Patching it takes
# about 10 ms and every surface of the fleet asked again, under the load cover and on the kill frame. Each text is patched once.
static var _power_codes: Array[Dictionary] = [{}, {}]   # not GPU: shader source text, plain and strained


static func power_code(code: String, strain := false) -> String:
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
	return code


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
		var part = q["mi"]
		var mi: MeshInstance3D = part as MeshInstance3D if is_instance_valid(part) else null
		if mi == null or mi.mesh == null or (mi.has_meta("fx_sealed_interior") and not mi.visible):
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
		# issue 4441: every size that throws it, so a small hull's scrap is painted too
		if not key.is_empty() and not melting(s) and (s.death_big or key == PILOT.GLASS or _small_open_bay(s)):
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
		var gtex := _glass_crack_texture(fx)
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


# The glass split always uses the companion hull test. Do the 27 hull
# rays and first web texture read with the opening cut, under cover.
static func _prepare_glass_break(fx, s) -> void:
	_glass_crack_texture(fx)
	twin_hull(s)


static func _glass_crack_texture(fx) -> Texture2D:
	if not fx.dstate.has("glass_crack_tex"):
		fx.dstate["glass_crack_tex"] = load(GLASS_CRACK) if ResourceLoader.exists(GLASS_CRACK, "Texture2D") else null
	return fx.dstate["glass_crack_tex"]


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
	var inherited: Vector3 = held_velocity(fx, s)
	s.set_meta("death_vent_style", "glass_edge_light" if s.faction == "glasswrights" else "directional_jet")
	var ignited: bool = fx.flash_at(p, fx.now, s.hull.L * 0.55, 44.0, 0.10)
	if ignited:
		load("res://fx/layers/core.gd").death_body(fx, s, p, n, fx.now, s.death_tier, false, pose, 0.30, 0.20)
		fx.light(p, fx.now, 0.10, 4.5, dcol(s, "light", FLOOK_W.core(s.faction)), 0)
	gas_puff(fx, s, p, n, fx.now, s.hull.L * 0.52, 0.62, inherited, pose)


# Issue 4382 (Playtest 8 note 038): the small hull's own chain blasts. Each pop is a step further along the plating from the
# killing hit toward the hull's middle, so the fire is seen to run inward before the break. Small, flash counted and rooted
# on real plating, like the vent on the killing frame; a spot with no plating under it is skipped. The trail carries the gas.
static func _small_chain(fx, s, lp: Vector3, ln: Vector3, i: int) -> void:
	if not is_instance_valid(s.root) or fx.ships.get(s.id) != s or s.has_meta("death_hidden") or fx.quality == "low": return
	var L: float = s.hull.L
	var inward := 1.0 if lp.x <= s.hull.c.x else -1.0
	var at := lp + Vector3(inward * L * (0.13 + 0.13 * float(i)), 0.0, 0.0)
	var hit: Dictionary = s.hull.ray(at + ln * L, -ln)
	if not hit.is_empty() and _pilot_surface_death(s): hit = s.hull.contact_surface(hit["p"], hit["n"])
	if hit.is_empty(): return
	var pose := _death_pose(s, s.get_meta("death_motion", Transform3D.IDENTITY))
	var p: Vector3 = pose * (hit["p"] as Vector3)
	var n: Vector3 = (pose.basis * (hit["n"] as Vector3)).normalized()
	if fx.flash_at(p, fx.now, L * 0.40, 36.0, 0.10):
		load("res://fx/layers/core.gd").death_body(fx, s, p, n, fx.now, s.death_tier, false, pose, 0.24, 0.18)
		fx.light(p, fx.now, 0.10, 3.0, dcol(s, "light", FLOOK_W.core(s.faction)), 0)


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
	# Issue 4256: the tell's pose runs on its own bounded clock, so a late cut holds the hull near its split pose.
	var pose_age := death_pose_age(s, age)
	var ease_age := tell_age(s, pose_age)
	var rot := Basis.IDENTITY if s.death_big else Basis.from_euler(Vector3(ease_age * 0.55, ease_age * 0.34, ease_age * 0.46))
	var push := Vector3.ZERO
	var pivot: Vector3 = s.hull.c
	var capital_calm: bool = s.death_tier == "capital" and fx.reduce_motion
	match -1 if capital_calm else int(s.get_meta("death_arch", -1)):
		BEATS.ARCH_TORCH:
			# issue 1586: the over-flaring drive shoves the hull forward into an arcing spiral
			rot = torch_turn(s, pose_age)
			push = rot * Vector3(1, 0, 0) * s.hull.L * torch_reach(pose_age) * tell_mass(s)
		BEATS.ARCH_ROLL:
			# a hard roll about the long axis, then a dead tumble
			rot = Basis.from_euler(Vector3(ease_age * 2.15, ease_age * 0.14, ease_age * 0.12))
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
	var motion := Transform3D(rot, s.root.global_basis.inverse() * velocity * pose_age + pivot - rot * pivot + push)
	s.set_meta("death_motion", motion)
	if not s.death_big: _small_trail(fx, s, age, motion)
	var hull_frame: Transform3D = s.root.global_transform * motion   # issue 4308: the same for every piece of this hull
	for pose in s.get_meta("death_poses", []):
		var part = pose["mi"]
		var mi: Node3D = part as Node3D if is_instance_valid(part) else null
		if mi != null and mi.is_inside_tree():
			mi.global_transform = hull_frame * (pose["pose"] as Transform3D)
	if s.has_meta("death_exact_tell"):
		var job: Dictionary = s.get_meta("cut_job", {})
		if s.cut_matches_damage(job): _show_exact_tell(fx, s, job)
		var tell = s.get_meta("death_tell_mesh") if s.has_meta("death_tell_mesh") else null
		if is_instance_valid(tell): tell.global_transform = _death_pose(s, motion)


# Issue 4256 (Playtest 7 notes 017, 020 and 025): a dying hull's pose is authored for its planned split. A late cut (the
# open-bay cut of Meridian's H8_23, or any cold cut) kept the pose running on the raw death age until the cold-cut wall:
# the torch's push grew with age squared, the tumble and the inherited drift kept going, and a destroyer floated several
# lengths before it broke. Past the planned split the pose clock eases to a stop within DEATH_POSE_HOLD seconds. Its rate
# is continuous there, so nothing jerks, and the hull waits for its cut close to the pose it was meant to break in.
const DEATH_POSE_HOLD := 0.18
# The torch's forward shove saturates at this share of the hull's length, at any age (it was 0.9 L age squared).
const TORCH_REACH_MAX := 0.7


static func death_pose_age(s, age: float) -> float:
	var span := float(s.get_meta("death_split", INF)) - float(s.get_meta("death_start", 0.0))
	if not is_finite(span) or span < 0.0 or age <= span:
		return age
	return span + DEATH_POSE_HOLD * (1.0 - exp(-(age - span) / DEATH_POSE_HOLD))


# How fast the pose clock runs at this death age: 1 before the planned split, then dying away.
static func death_pose_rate(s, age: float) -> float:
	var span := float(s.get_meta("death_split", INF)) - float(s.get_meta("death_start", 0.0))
	if not is_finite(span) or span < 0.0 or age <= span:
		return 1.0
	return exp(-(age - span) / DEATH_POSE_HOLD)


# A break this close past its planned split (a frame or so) is on time and keeps the full drift.
const BREAK_ON_TIME := 0.05


# Issue 4256 (Astra review): how much of the pre-death drift the hull still has now. A late cut slows it with the held
# pose. The break freezes it (_stamp_break_rate): what leaves after the pieces part, such as a core blast 0.28 s later,
# carries the drift the hull broke with, so an on-time death keeps the full drift throughout.
static func held_rate(fx, s) -> float:
	if s.has_meta("death_break_rate"):
		return float(s.get_meta("death_break_rate", 1.0))
	if not s.has_meta("death_start"):
		return 1.0
	return death_pose_rate(s, maxf(float(fx.now) - float(s.get_meta("death_start", 0.0)), 0.0))


static func _stamp_break_rate(fx, s) -> void:
	if s.has_meta("death_break_rate"):
		return
	var on_time: bool = float(fx.now) - float(s.get_meta("death_split", INF)) <= BREAK_ON_TIME
	s.set_meta("death_break_rate", 1.0 if on_time else held_rate(fx, s))


# The pre-death drift every piece, shred, vent and card of this death inherits. Read this, never the raw meta.
static func held_velocity(fx, s) -> Vector3:
	return s.get_meta("death_velocity", Vector3.ZERO) * held_rate(fx, s)


# The torch's shove in hull lengths: the authored 0.9 a squared near the start, bounded by TORCH_REACH_MAX.
static func torch_reach(a: float) -> float:
	return TORCH_REACH_MAX * tanh(0.9 * a * a / TORCH_REACH_MAX)


# The shove's rate in hull lengths a second, on the pose clock.
static func torch_reach_rate(a: float) -> float:
	var th := tanh(0.9 * a * a / TORCH_REACH_MAX)
	return 1.8 * a * (1.0 - th * th)


# Issue 4382 (Playtest 8 note 038): a small hull's tumble started at full rate on the killing frame, so it looked thrown,
# not heavy. Its turn now builds up over TELL_EASE seconds, slower for the heavier destroyer. The pose clock above and the
# torch's reach keep their own math; the break reads the same pose (_break_up_inner), so the pieces leave where it was.
const TELL_EASE := 0.55


static func tell_mass(s) -> float:
	return 0.76 if s.death_tier == "destroyer" else 0.90


static func tell_age(s, pose_age: float) -> float:
	return pose_age * (0.25 + 0.75 * smoothstep(0.0, TELL_EASE, pose_age)) * tell_mass(s)


static func torch_turn(s, pose_age: float) -> Basis:
	var a := tell_age(s, pose_age)
	return Basis.from_euler(Vector3(a * 0.35, a * 1.65, a * 0.25))


# Issue 4256: whether a hull's split parts its pieces on the damped strained-death path (slow, settling, mostly turning
# about the vertical). Every metal hull with the strained death on, and a small Chorus hull too.
static func calm_split(fx, s, organic: bool) -> bool:
	return fx.death_story and (not organic or not s.death_big)


static func _legacy_organic_tell(fx, s) -> void:
	var point: Dictionary = s.hull.random_sample(-1, 2.0)
	if point.is_empty(): return
	# Issue 3887 (RULEBOOK 6.9a): the leak is the authored Chorus ichor vent on the hide (was a pooled mist sprite).
	DEATH_VFX.emit_chorus_ichor(fx, s, s.to_world(point.p), s.dir_world(point.n), fx.now, s.hull.L * 0.13, 0.84,
		held_velocity(fx, s), null, s.xf())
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
	if job.get("built", false) and _waits_for_paint(s.faction) and not job.get("paint_ready", false):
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
	var paint_cap := _wreck_paint_deadline(s) if s.dead and _waits_for_paint(s.faction) else INF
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
			if not fx.take_split_turn(s, deadline, s.death_big):
				fx.later(fx.now + 0.000001, _break_up_when_ready.bind(fx, s, cause, tint, deadline))
				return
			if s.has_meta("cut_stale_fallback"):
				s.remove_meta("cut_stale_fallback")
			fx.pend("split:collect_cut", t0)
			_break_up(fx, s, cause, tint, job)
			return
	if prev_ready and (not worker_done or paint_expired):
		if _hold_for_exact_tell(fx, s, cause, tint, deadline, prev, paint_cap): return
		if not fx.take_split_turn(s, deadline, s.death_big):
			fx.later(fx.now + 0.000001, _break_up_when_ready.bind(fx, s, cause, tint, deadline))
			return
		fx.discard_ship_cut(s)
		fx.pend("split:collect_cut", t0)
		_break_up(fx, s, cause, tint, prev)
		return
	var stale: Dictionary = s.get_meta("cut_stale_fallback") if s.has_meta("cut_stale_fallback") else {}
	var use_stale: bool = not prev_ready and _usable_cut_fallback(stale)
	# Issue 4382 (Playtest 8 notes 009 and 018): with a built cut in hand, the planned end of the tell is as long as the hull
	# waits for a better one. It used to hold for the cold-cut wall and its grace, up to seven seconds of a dead ship.
	var stale_due: bool = use_stale and fx.now >= deadline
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
		if not uploading_at_cap and not stale_due and (fx.now < deadline or _cut_wall_open(waited, cut, job)):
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
	if not fx.take_split_turn(s, deadline, s.death_big):
		fx.later(fx.now + 0.000001, _break_up_when_ready.bind(fx, s, cause, tint, deadline))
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
	if not fx.dstate.has("tear_mat"): return -INF # Keep the planned overlay until the strip is ready.
	var pieces: Variant = job.get("out")
	if not pieces is Array or pieces.is_empty(): return -INF
	var pc0: Dictionary = pieces[0]
	var mesh := pc0.get("tell_mesh") as ArrayMesh
	if not pc0.has("tell_mesh") and pc0.has("tell_edges"):
		mesh = PILOT.seam_mesh(pc0["tell_edges"] as PackedVector3Array, pc0.get("tell_arrays", []))
		pc0.erase("tell_arrays")
		pc0["tell_mesh"] = mesh
	if mesh == null: return -INF
	var old = s.get_meta("death_tell_mesh") if s.has_meta("death_tell_mesh") else null
	if is_instance_valid(old):
		if old.mesh == mesh: return float(old.get_meta("full"))
		old.hide()
		old.queue_free()
	var tl: DeathTimeline = s.get_meta("death_timeline")
	var start: float = s.get_meta("death_start")
	var opening := maxf(fx.now, start + tl.tear_open)
	var full := maxf(opening + 0.30, start + tl.tear_full)
	var grow: Array = s.get_meta("death_grow")
	# Inherit the plan's heat even on a late cut. The hold deadline still uses full.
	var m: ShaderMaterial = fx.dstate["tear_mat"].duplicate()
	m.set_shader_parameter("edge_strip", true)
	m.set_shader_parameter("open_a", Vector2(start + tl.tear_open, start + tl.tear_full))
	m.set_shader_parameter("grow", grow[0])
	m.set_shader_parameter("half_span", grow[1])
	m.set_shader_parameter("centre", s.hull.c)
	var merid := MERIDIAN.active(s)
	# Issue 3139 r3 (Neon look 3139r2 item 5): a Meridian tell sits a little proud of stepped decks, in saturated blue.
	m.set_shader_parameter("lift", minf(s.hull.L * 0.0015, MERIDIAN.TELL_LIFT) if merid else minf(s.hull.L * 0.0006, 0.025))
	m.set_shader_parameter("lift_px", MERIDIAN.TELL_LIFT_PX if merid else 0.35)
	_tear_colours(m, s, true)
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

# The planned mask and the cut mesh share the same colours and the same hull-space coordinates.
static func _tear_colours(m: ShaderMaterial, s, strip: bool) -> void:
	var merid := MERIDIAN.active(s)
	var rim := MERIDIAN.TELL if merid else dcol(s, "rim", FLOOK_W.core(s.faction))
	var tip := MERIDIAN.TIP if merid else FLOOK_W.core(s.faction).lerp(Color.WHITE, 0.58)
	m.set_shader_parameter("molten", s.faction == "sunward")
	m.set_shader_parameter("pigment" if strip else "ember", Vector3(rim.r, rim.g, rim.b))
	m.set_shader_parameter("tip_col" if strip else "tip", Vector3(tip.r, tip.g, tip.b))


# Orient the mask and the chain blast sites from the hit side, or from starboard without a recent hit.
static func _grow_dir(fx, s, axis: Vector3) -> Vector3:
	var h = s.hull
	var side := Vector3(0.0, 0.0, float(h.stb_z))
	var last := _killing_hit(fx, s)
	if last.size() >= 3 and fx.now - float(last[2]) < 2.0:
		side = (last[0] as Vector3) - h.c
	side -= axis * side.dot(axis)
	side.y *= 0.35   # the tear runs across the beam more than over the top
	if side.length() < 1e-3: side = Vector3(0.0, 0.0, 1.0)
	return -side.normalized()


# Beat 1. Each break heats in place.
# Chain blasts keep their own sites and times, or a cook-off walks the length of the hull. A capital shudders.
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
	m.set_shader_parameter("centre", h.c)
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
	if not dstyle(s).is_empty() or s.faction == "chorus":
		_tear_colours(m, s, false)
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
const STORY_DAMP := LEASH.STORY_DAMP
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
	var amp := 0.0 if s.faction == "sunward" or MERIDIAN.active(s) else L * STRAIN_AMP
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
	var inherited: Vector3 = held_velocity(fx, s)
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
	# Keep the chain's staggered sites across the beam independent of the strip's uniform heat.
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
		var inherited: Vector3 = held_velocity(fx, s)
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
			var gap := 0.0 if labelled else absf(PLAN._break_f(joint, p) if joint.has("waves") else (p - at).dot(n))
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
			held_velocity(fx, s) * 0.5))
	if fx.quality != "low":
		# The split already throws real chips and plates. An unvented core adds only two pieces, not a fan of lines.
		_burn_split_sparks(fx, 22 if capital else 16)
		if gas_vents == 0:
			var L: float = s.hull.L
			var inherited: Vector3 = held_velocity(fx, s)
			var drift := away_w * L * (0.12 if cause in ["big", "ram"] else 0.06)
			_spawn_ship_debris(fx, s, p, inherited + drift, 2, L * 0.012, STORY_DEBRIS_DAMP, false, frame)
	# The old Glasswright dust used five draws per sprite. Keep downstream timings and scatter seeded.
	var style := boom_style(s)
	if style == "shatter" and fx.quality != "low": _burn_split_sparks(fx, 36)
	if style == "peel": fx.dim_scene(fx.now + 0.20)


static func _queue_body_puff(fx, s, p: Vector3, frame: Transform3D, px: float, node: Node3D = null) -> void:
	if dsmoke(s) <= 0.0: return
	var inherited: Vector3 = held_velocity(fx, s)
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
		var inherited: Vector3 = held_velocity(fx, s)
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
	var inherited: Vector3 = held_velocity(fx, s)
	# issue 1752: one magazine pulse per accepted pop (a hidden hull or a missed ray above plays nothing)
	var sx = fx.sound() if fx.has_method("sound") else null
	if sx != null:
		sx.play("death_magazine", {"pos": pw, "death": true})
	var origin: Vector3 = pw if _pilot_surface_death(s) else pw + nw * h.L * 0.015
	if _pilot_surface_death(s): fx.record_surface_origin(s, "death flash", origin, pose)
	# Magazine pops stay soft. Stage 2 uses canonical death_sunward_core without legacy heavy_hit overlays.
	if _sunward_tear(s):
		var card := DEATH_VFX.emit_sunward_seam_blast(fx, s, origin, nw, fx.now, s.death_tier, 0.24, true, pose, null,
			"magazine_pop", -1, 0.30)
		if card: card.material_override.set_shader_parameter("sunward_fire", true)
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
	var inherited: Vector3 = held_velocity(fx, s)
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
	var inherited: Vector3 = held_velocity(fx, s)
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
	var twin: bool = not sunward and twin_hull(s)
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
			var on := node
			var site := sites[sidx]
			if twin and (site.z > s.hull.c.z) != (made % 2 == 0):   # issue 4441: a twin hull's blasts take turns between its hulls
				for seat: Array in _twin_seats(s, nodes, node, site):
					if (seat[1].z > s.hull.c.z) == (made % 2 == 0):
						on = seat[0]
						site = seat[1]
			fx.later(t, _secondary_on.bind(fx, s, weakref(on), site, seam_i))
			made += 1


# Up to five sites on one piece's own plating, facing up toward the battle camera, spread apart.
static func _piece_sites(h, seeds: PackedVector3Array, cen: Vector3, count: int, plan := {}, index := -1, off_break := 0.0) -> PackedVector3Array:
	return SECTION._piece_sites_in(h.sp, h.sn, seeds, cen, count, plan, index, off_break)


# Issue 2966 r9 (Neon look r8: a pure-white orb in the open stern cavity, clipping hard across the fin). Traced on a
# headless replay of the pilot row: the still at split + 2.0 s lands on a post-split secondary (_secondary_on), a staged
# blast card up to 140 px at the battle camera (about 10 game units, two thirds of the Vigil's beam), whose plating site
# was drawn next to the torn stern face after the rebake, so the card sat in the open rooms. Sunward secondaries now
# keep off the breaks (this share of the length), so they go off on whole plating, and their card is capped (below).
const SUNWARD_SITE_OFF_BREAK := 0.10
const SUNWARD_SECONDARY_MAX_PX := 100.0
# The playbook's floor for a wreck secondary's drawn size at the battle camera (issue 484); issue 3887 holds it on the card.
const SECONDARY_FLOOR_PX := 75.0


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
	for part in wreck["nodes"]:
		if not is_instance_valid(part): continue
		var node: Node3D = part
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
						var gap := absf(PLAN._break_f(br, v) if br.has("waves") else (v - br_at).dot(br_n))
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
			var d := absf(PLAN._break_f(br, v) if br.has("waves") else (v - br_at).dot(br_n))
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
	for part in wreck.get("nodes", []):
		if not is_instance_valid(part) or part.has_meta("glued"): continue
		var nd: Node3D = part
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
	var card := DEATH_VFX.emit_seam_blast(fx, s, p, n, fx.now, tier, beat, true, frame, node, role, seam_index, life, 0.0, 1.0,
		profile["asset"], profile["mode"], FLOOK_W.core(s.faction))
	if card and s.faction == "sunward": card.material_override.set_shader_parameter("sunward_fire", true)
	return card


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
		fx.later(at, _twin_blast.bind(fx, s, wreck, weakref(node), local, tint, tl, bi))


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


# Issue 4441 (Playtest 9 note 008, the Glasswright Prism I15_11): a twin hull is open along most of its middle, with plating on
# both sides of it. Measured once from the hull's own top: a station counts when its middle is a gap, or a valley at least a
# quarter of the hull's height deep.
static func twin_hull(s) -> bool:
	if s.has_meta("twin_hull"): return bool(s.get_meta("twin_hull"))
	var h = s.hull
	var open := 0
	for k in 9:
		var tops: Array[float] = []
		for side: float in [-0.25, 0.0, 0.25]:
			var hit: Dictionary = h.ray(Vector3(h.box.position.x + h.box.size.x * 0.1 * (k + 1), h.c.y + h.L, h.c.z + h.W * side), Vector3.DOWN)
			tops.append(float(hit["p"].y) if not hit.is_empty() else -INF)
		if is_finite(tops[0]) and is_finite(tops[2]) and minf(tops[0], tops[2]) - tops[1] > h.box.size.y * 0.25: open += 1
	s.set_meta("twin_hull", open >= 6)
	return open >= 6


# Where a twin hull answers a blast at `at` (ship space): [wreck node, point, normal] on the other hull, or one on each hull when
# the blast is on a collar between them. Empty on any other hull. A section that spans both hulls carries both seats; a ship
# that parted lengthwise gives the facing section.
static func _twin_seats(s, nodes: Array, node: Node3D, at: Vector3) -> Array:
	var out: Array = []
	if not twin_hull(s): return out
	var h = s.hull
	var mid: float = h.c.z
	var collar: bool = absf(at.z - mid) < float(h.W) * 0.05
	for z: float in ([mid - h.W * 0.25, mid + h.W * 0.25] if collar else [2.0 * mid - at.z]):
		var hit: Dictionary = {} if collar else h.contact_surface(Vector3(at.x, at.y, z), Vector3.UP, true)
		if hit.is_empty(): hit = h.ray(Vector3(at.x, h.c.y + h.L, z), Vector3.DOWN)
		if hit.is_empty() or (float(hit["p"].z) - mid) * (z - mid) <= 0.0: continue
		var on := node
		var cen: Vector3 = node.get_meta("piece_cen", Vector3.ZERO)
		if absf(cen.z - mid) > float(h.W) * 0.15 and (cen.z - mid) * (z - mid) < 0.0:
			var want := Vector3(cen.x, cen.y, 2.0 * mid - cen.z)
			for nd in nodes:
				if is_instance_valid(nd) and want.distance_squared_to(nd.get_meta("piece_cen", Vector3.ZERO)) \
						< want.distance_squared_to(on.get_meta("piece_cen", Vector3.ZERO)): on = nd
		out.append([on, hit["p"], hit["n"]])
	return out


# The other hull answers a core or seam blast with the same soft card, which is never a counted flash (_seam_card).
static func _twin_blast(fx, s, wreck: Dictionary, node_ref: WeakRef, local: Vector3, tint: Color, tl: DeathTimeline, seam_index: int) -> void:
	var node := node_ref.get_ref() as Node3D
	if not piece_open(fx, node) or _sunward_tear(s): return
	for seat: Array in _twin_seats(s, wreck["nodes"], node, local + (node.get_meta("piece_cen", Vector3.ZERO) as Vector3)):
		_extra_seam_blast(fx, s, weakref(seat[0]), (seat[1] as Vector3) - (seat[0].get_meta("piece_cen", Vector3.ZERO) as Vector3),
			seat[2], tint, tl, seam_index)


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
		var tell = s.get_meta("death_tell_mesh")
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
			# Issue 4540: its own cold copies, so the wounds go dark with the hull (R423, R425) and the live ship's never change
			copy.material_override = child.material_override.duplicate() if child.material_override != null else null
			_wreck_power_off(copy.material_override)
			copy.cast_shadow = child.cast_shadow
			node.add_child(copy)
			copy.global_transform = child.global_transform
	_hide_ship(fx, s)
	var drift := node.basis.x * 0.45
	drift.y = 0.0
	# issue 1586: a burnout drifts dead with a gentle pitch and roll
	var dead_drift: bool = str(s.get_meta("death_cause", "dark")) == "dark"
	LEASH._cache_leash_geometry(node)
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
	_stamp_break_rate(fx, s)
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
	var inherited: Vector3 = held_velocity(fx, s)
	if int(s.get_meta("death_arch", -1)) == BEATS.ARCH_TORCH and s.has_meta("death_start"):
		# issue 1586 (Neon on PR 1666): the torch's pieces keep the spiral's forward speed (the push's rate), capped
		# Issue 4256: on the bounded pose clock, so a late cut's pieces leave at the held pose's slowed rate
		var raw_age: float = maxf(fx.now - float(s.get_meta("death_start")), 0.0)
		var ta := death_pose_age(s, raw_age)
		var rot_t := torch_turn(s, ta)
		var reach_rate := torch_reach_rate(ta) * tell_mass(s) * held_rate(fx, s)
		inherited += (s.root.global_basis * (rot_t * Vector3(1, 0, 0) * h.L * reach_rate)).limit_length(h.L * 1.2)
	# issue 1077 (prototype): the strained hull's wreck stays grouped where it broke
	var story: bool = fx.death_story and s.death_big and not organic
	var opening_kick: bool = story and _sunward_tear(s) and not s.has_meta("death_spin") and cause != "tidal"
	# Ryan, Nov 21 2026 (in game): frigates and destroyers still broke apart wildly and their pieces spun off very far.
	# With the strained death on, a small metal hull's pieces part the same calm way as a big one's: slow, damped to rest
	# about a fifth of a length apart, turning mostly about the vertical, no shoving from each other
	# Issue 4256 (Playtest 7 note 017, "ship deaths are kinda weightless, they just spin off randomly", a Chorus battle):
	# a small Chorus hull's halves part the same damped way. Only a big Chorus hull keeps its own rupture and leash.
	var calm: bool = calm_split(fx, s, organic)
	if organic:
		pass
	elif calm:
		_spawn_ship_debris(fx, s, break_origin, inherited, 2 + w * 2, h.L * 0.025, STORY_DEBRIS_DAMP, false, xf)
	else:
		_spawn_ship_debris(fx, s, break_origin, inherited, 4 + w * 3, h.L * 0.025, 0.0, false, xf)
	if not s.death_big:   # issue 4540: a big hull's kick lands with its core flash (fx.gd resolve_death_core)
		var destroyer: bool = s.death_tier == "destroyer"   # issue 4748: it breaks harder than a frigate, still with no stop (R73)
		fx.punch(T, 0.009 if destroyer else 0.006, center)
		fx.shake(T, 0.28 if destroyer else 0.22, center)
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
		# Issue 4928 (G4-1): hero main hulk section keeps 4-cascade shadows; secondary wreck chunks skip shadow passes.
		if not is_main:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mi)
		if not organic or not wet.is_empty():
			mi.set_instance_shader_parameter(&"rupture_depth_plane", depth)
		fx.pend("split:mesh_install", mesh_start)
		LEASH._cache_leash_geometry(node)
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
		# The tear and the later arcs share the same first site. Sample and
		# filter the piece once, including the empty-lip centre fallback.
		var arc := boom_style(s) == "arc"
		var face_sites := _edge_sites(pc, cen, face_view, 8 if arc else (2 if organic else 6), organic)
		var tear_site := Vector3.ZERO if face_sites.is_empty() else face_sites[0]
		if _pilot_surface_death(s):
			var skin: Dictionary = h.contact_surface(cen + tear_site, face_view, true)
			if not skin.is_empty(): tear_site = skin.p - cen
		else:
			tear_site += face_view * h.L * 0.02
		node.set_meta("tear_site", tear_site)
		# R367 round 2: a Hegemony break's arcs are pinned to points on each piece's own torn face (Artoo on PR 1418)
		if arc: node.set_meta("arc_sites", face_sites)
		# Issue 3887 (Ryan's Dec 9 late-aftermath rule 3): every piece keeps real points on its own torn face, so a late
		# cable, arc or spark burst (fx_death_beats.gd) anchors on bulkhead edge sites, never in the gap between pieces. A
		# piece with no kept cut edge gets none (never its centre), and the beats fall back to its tear_site.
		elif not organic: node.set_meta("face_sites", face_sites)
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
		# Issue 4256: a small Chorus hull's calm halves turn the same weighted way, never tumbling on a random axis
		if (s.death_big and not organic) or calm:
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
			vel = LEASH._steer(node, T)[0]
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
				var sites := face_sites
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
	if PILOT.death_key(s) == PILOT.GLASS and not melting(s) and not wreck["nodes"].is_empty():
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
		# just after the skin bursts. A small one has no beat, and is done as it bursts.
		if s.has_meta("death_timeline"):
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
		fx.later(T + tl.core_delay, _twin_blast.bind(fx, s, wreck, weakref(lip), local, tint, tl, first_bi))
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
	var seats := _twin_seats(s, nodes, lip, hit["p"])   # issue 4441: a twin hull sheds its glass from both hulls
	if seats.size() < 2: seats.push_front([lip, hit["p"], hit["n"]])
	for seat: Array in seats:   # into the world, each on its own section
		var at: Transform3D = seat[0].global_transform * Transform3D(Basis.IDENTITY, -(seat[0].get_meta("piece_cen", Vector3.ZERO) as Vector3))
		seat.assign([at, at * (seat[1] as Vector3), at.basis * (seat[2] as Vector3)])
	frame = seats[0][0]
	var p: Vector3 = seats[0][1]
	var n: Vector3 = seats[0][2]
	var twin: Array = seats[1] if seats.size() > 1 else []
	if PILOT.glass_scrap(fx, s, frame, p, n, inherited, twin):
		fx.record_surface_origin(s, "death debris", p, frame)
		if not twin.is_empty(): fx.record_surface_origin(s, "death debris", twin[1], twin[0])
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
		LEASH._cache_leash_geometry(node)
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
	var inherited: Vector3 = held_velocity(fx, s)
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
		var card := DEATH_VFX.emit_sunward_seam_blast(fx, src, p, away, fx.now, band, 1.0, soft, frame, wreck,
			"seam_break_blast", seam_idx, SUNWARD_SPLIT_LIFE)
		if card: card.material_override.set_shader_parameter("sunward_fire", true)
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
const MACHINE_SKIN := 0.002      # of the length: how far the plan grows a machine's box
const WAVE_PEAK := 1.0 + 0.55 + 0.55 * 0.55   # a tear's three waves at their longest, in first waves (PLAN._waves)
const SYNTH_YAW := 12.0         # degrees: how far an added breakup joint is turned off square
const BREAKUP_MIN := 0.15       # of the length: the smallest piece a breakup may leave (0.2 left most real hulls in two)
const BREAKUP_SNAP_S := 0.95    # seconds after the split: a late snap
const BREAKUP_K_LIN := LEASH.BREAKUP_K_LIN          # per second, how fast a planned piece's drift dies away
const BREAKUP_K_ANG := LEASH.BREAKUP_K_ANG  # ... and its turn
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
	var last := _killing_hit(fx, s)
	if has_layout and last.size() >= 1 and last[0] is Vector3:
		var brs: Array = plan["breaks"]
		var nb := 0
		for bi in brs.size():
			if _joint_gap(brs[bi], last[0]) < _joint_gap(brs[nb], last[0]): nb = bi
		if nb != int(plan["bite_break"]): s.set_meta("death_crack", nb)
	var can_cookoff: bool = s.faction != "glasswrights" and cause in ["blast", "big"] and last.size() >= 3 \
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
		var base: Vector3 = LEASH.leash_centre(row[0]) - c0
		var lim := _rest_reach(an, LEASH.leash_half(row[0]))
		reach = minf(reach, lim)
		k = minf(k, _within_k(base, row[1], lim))
		if Vector2(base.x + row[1].x, base.z + row[1].z).length() > lim: fits = false
	if fits: return
	var spots: Array = []
	for row: Array in rests:
		var at: Vector3 = LEASH.leash_centre(row[0]) - c0 + (row[1] as Vector3) * k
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
	node.set_meta("rest_yaw", LEASH.heading(node) + yaw)


static func heading(node: Node3D) -> float:
	return LEASH.heading(node)


# The piece across the joint that did not break rides on its neighbour: a child of that piece's node, still frozen, so it
# moves and turns with it. A late breakup lets it go BREAKUP_SNAP_S later.
static func _glue(fx, s, wreck: Dictionary, bu: Dictionary) -> void:
	var child = bu["child_node"]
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
	# Keep the nearest distance as each site joins. Six sites used to
	# rescan 1+2+3+4+5 distances per candidate on the split frame.
	var nearest_site := PackedFloat64Array()
	nearest_site.resize(candidates.size())
	nearest_site.fill(INF)
	for j in count:
		var best := candidates[0]
		var score := -INF
		for i in candidates.size():
			var p := candidates[i]
			var rank := p.dot(view)
			if j > 0:
				nearest_site[i] = minf(nearest_site[i], p.distance_to(sites[j - 1]))
				rank = rank * 0.35 + nearest_site[i]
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


# ---------------------------------------------------------------- wrecks that block and wrecks that lie low (issue 4135)
# Both stay until the battle ends (issue 4441, Ryan's Playtest 9 pick, wrecks: keep). One that blocks its hex ("hulk") holds the
# battle plane; any other ("clear") darkens, sinks below the ships and rests there, so an open hex still looks open. The rules decide which, through the anchor the battle lays before the death
# (anchor_wreck, on the rules "wreck" event): a cruiser or bigger that will not rise leaves one, while frigates,
# destroyers, Eclipse hulls that will rise and deaths on a hex that cannot hold a wreck leave none.
# A clear wreck is never shrunk or see-through. It goes when its ship rises (clear_wreck), the battle resets, or the 24 wreck
# cap needs its place. Its plates are stamped with the death that made them (death_gen), so none of that touches a later wreck.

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
	if wreck["fate"] == "clear":
		wreck["sink"] = clampf(float(s.hull.L) * BREAKUP.CLEAR_SINK_L, BREAKUP.CLEAR_SINK.x, BREAKUP.CLEAR_SINK.y)
		_watch_riser(fx, s)


# A clear wreck's piece says when its last late beat may start, so every late callback can ask the piece it rides.
static func _mark_last_beat(wreck: Dictionary, node: Node3D) -> void:
	if wreck["fate"] == "clear": node.set_meta(&"last_beat", float(wreck["t0"]) + BREAKUP.CLEAR_LAST_S)


# False once a wreck piece is gone, or cooling too far for a blast, ember or twitch on it to belong.
static func piece_open(fx, node) -> bool:
	return is_instance_valid(node) and not node.is_queued_for_deletion() \
		and float(fx.now) <= float(node.get_meta(&"last_beat", INF))


static func _age_clear_wrecks(fx) -> void:
	for w: Dictionary in fx.dstate["wrecks"]:
		if w.get("fate", "") != "clear" or w.get("laid", false): continue
		var age: float = fx.now - float(w["t0"])
		if age < BREAKUP.CLEAR_FADE_S: continue
		_dim_clear(w, smoothstep(BREAKUP.CLEAR_FADE_S, BREAKUP.CLEAR_LIFE_S, age))
		if age >= BREAKUP.CLEAR_LIFE_S: w["laid"] = _sink_clear(fx, w)


# Darkens the plating through the paint tint every wreck skin already carries (hull_albedo, on materials made for this wreck
# alone), so a live sister ship keeps its paint and no shader or pipeline is added in battle. A few steps are enough to look smooth.
static func _dim_clear(w: Dictionary, share: float) -> void:
	var shade := lerpf(1.0, BREAKUP.CLEAR_SHADE, share)
	var was: float = w.get("shade", 1.0)
	if shade == was or (share < 1.0 and was - shade < 0.03): return
	w["shade"] = shade
	if not w.has("paint"):
		var skins: Array = []
		for nd in w["nodes"] + w.get("frags", []):
			if is_instance_valid(nd): _collect_skins(nd, skins)
		w["paint"] = {}
		for mi: MeshInstance3D in skins:
			if mi.mesh == null: continue
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i)
				var tone: Variant = m.get_shader_parameter(&"hull_albedo") if m is ShaderMaterial else null
				if w.get("hulk", false) and m is BaseMaterial3D: tone = m.albedo_color   # _hulk made this copy too
				if tone is Color: w["paint"][m] = tone
	for m: Material in w["paint"]:
		var tone: Color = w["paint"][m]
		var dark := Color(tone.r * shade, tone.g * shade, tone.b * shade, tone.a)
		if m is ShaderMaterial: m.set_shader_parameter(&"hull_albedo", dark)
		else: (m as BaseMaterial3D).albedo_color = dark


# Lowers each piece below the battle plane on its own clock, once it has left the physics space (a body there is locked to its
# height). True when every piece has come to rest at its depth.
static func _sink_clear(fx, w: Dictionary) -> bool:
	var laid := true
	for nd in w["nodes"] + w.get("frags", []):
		if not is_instance_valid(nd): continue
		if nd is RigidBody3D and not nd.freeze:
			laid = false
			continue
		if not nd.has_meta(&"sink_from"): nd.set_meta(&"sink_from", Vector2(nd.global_position.y, fx.now))
		var from: Vector2 = nd.get_meta(&"sink_from", Vector2.ZERO)
		var share := smoothstep(0.0, BREAKUP.CLEAR_SINK_S, float(fx.now) - from.y)
		nd.global_position.y = from.x - float(w.get("sink", BREAKUP.CLEAR_SINK.x)) * share
		laid = laid and share >= 1.0
	return laid


static func _collect_skins(node: Node, out: Array) -> void:
	for ch in node.get_children():
		if ch.has_meta(&"wreck_skin") and not out.has(ch): out.append(ch)
		_collect_skins(ch, out)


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
	if fx.dstate.has("lethal_precuts"): _update_lethal(fx)
	if not fx.dstate.has("wrecks"):
		return
	_age_clear_wrecks(fx)
	if fx.dstate.has("riser_marks"): _update_riser_marks(fx)
	# issue 1236: a blocking wreck's new pieces are measured where they were made, before anything below moves them
	LEASH._leash_mark(fx)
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
	LEASH._leash(fx, dt)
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


# ---------------------------------------------------------------- issue 4253: wreck leash facades
# The wreck leash lives in fx_death_leash.gd; these keep DEATH.LEASH_*, DEATH.anchor_wreck, DEATH.leashed_nodes and the rest.
const LEASH_SOFT := LEASH.LEASH_SOFT
const LEASH_BRAKE := LEASH.LEASH_BRAKE
const LEASH_PULL := LEASH.LEASH_PULL
const LEASH_SHRINK_FROM := LEASH.LEASH_SHRINK_FROM
const MAIN_BRAKE := LEASH.MAIN_BRAKE
const LEASH_SETTLED := LEASH.LEASH_SETTLED
const WRECK_SETTLE_AGE := LEASH.WRECK_SETTLE_AGE
const WRECK_REST_SPEED_SQ := LEASH.WRECK_REST_SPEED_SQ
const WRECK_REST_SPIN_SQ := LEASH.WRECK_REST_SPIN_SQ


static func anchor_wreck(fx, id: String, centre: Vector3, radius: float) -> void:
	LEASH.anchor_wreck(fx, id, centre, radius)


static func wreck_pieces(fx, id: String) -> int:
	return LEASH.wreck_pieces(fx, id)


static func leashed_nodes(fx, id: String, main_only := false) -> Array:
	return LEASH.leashed_nodes(fx, id, main_only)


static func _debris_leash(body: RigidBody3D) -> String:
	return LEASH._debris_leash(body)


static func _moving_plate(b) -> bool:
	return LEASH._moving_plate(b)


static func _leash_mark(fx) -> void:
	LEASH._leash_mark(fx)


static func _leash(fx, dt: float) -> void:
	LEASH._leash(fx, dt)


static func _steer(nd: Node3D, now: float) -> Array:
	return LEASH._steer(nd, now)


static func leash_centre(nd: Node3D) -> Vector3:
	return LEASH.leash_centre(nd)


static func leash_half(nd: Node3D) -> float:
	return LEASH.leash_half(nd)


static func _cache_leash_geometry(nd: Node3D) -> void:
	LEASH._cache_leash_geometry(nd)


static func _measure_reach(nd: Node3D) -> void:
	LEASH._measure_reach(nd)


static func _born(nd: Node3D, an: Dictionary) -> float:
	return LEASH._born(nd, an)


static func _rest_limit(nd: Node3D, an: Dictionary, whole := false) -> float:
	return LEASH._rest_limit(nd, an, whole)


static func _leash_vel(nd: Node3D, v: Vector3, an: Dictionary, dt: float, whole := false) -> Vector3:
	return LEASH._leash_vel(nd, v, an, dt, whole)


static func _leash_clamp(nd: Node3D, an: Dictionary, hard := -1.0) -> void:
	LEASH._leash_clamp(nd, an, hard)
